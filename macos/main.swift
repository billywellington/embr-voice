import Cocoa
import Speech
import AVFoundation
import Carbon.HIToolbox

let orange = NSColor(calibratedRed: 1, green: 0.47, blue: 0.24, alpha: 1)
func label(_ s:String, _ size:CGFloat, _ bold:Bool = false) -> NSTextField {
    let l = NSTextField(wrappingLabelWithString:s)
    l.font = .systemFont(ofSize:size, weight:bold ? .semibold : .regular)
    l.textColor = bold ? .white : .secondaryLabelColor
    l.alignment = .center
    return l
}
enum Phase { case ready, asking, recording, finishing }
final class Voice: NSObject, NSApplicationDelegate {
    var window:NSWindow!
    var pill:NSPanel!
    let status = NSStatusBar.system.statusItem(withLength:NSStatusItem.variableLength)
    let action = NSButton()
    let hint = label("",14)
    let preview = NSTextView()
    let paste = NSButton(checkboxWithTitle:"Paste into the active app",target:nil,action:nil)
    let badge = label("",14,true)
    let toggleItem = NSMenuItem(title:"Start dictation",action:#selector(toggle),keyEquivalent:"")
    var hot:EventHotKeyRef?
    var engine:AVAudioEngine?
    var speech:SFSpeechRecognizer?
    var request:SFSpeechAudioBufferRecognitionRequest?
    var task:SFSpeechRecognitionTask?
    var timer:Timer?
    var target:pid_t?
    var phase = Phase.ready
    var session = UUID()
    var latest = ""
    func applicationDidFinishLaunching(_ notification:Notification) {
        NSApp.appearance = NSAppearance(named:.darkAqua)
        let bar = NSMenu()
        let root = bar.addItem(withTitle:"Embr Voice",action:nil,keyEquivalent:"")
        let menu = NSMenu()
        root.submenu = menu
        menu.addItem(withTitle:"Quit Embr Voice",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        let edit = bar.addItem(withTitle:"Edit",action:nil,keyEquivalent:"")
        edit.submenu = NSMenu(title:"Edit")
        edit.submenu?.addItem(withTitle:"Copy",action:#selector(NSText.copy(_:)),keyEquivalent:"c")
        edit.submenu?.addItem(withTitle:"Select All",action:#selector(NSText.selectAll(_:)),keyEquivalent:"a")
        NSApp.mainMenu = bar
        let tray = NSMenu()
        tray.addItem(toggleItem)
        tray.addItem(withTitle:"Show Embr Voice",action:#selector(show),keyEquivalent:"")
        tray.addItem(.separator())
        tray.addItem(withTitle:"Quit Embr Voice",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        status.menu = tray
        status.button?.image = NSImage(systemSymbolName:"waveform",accessibilityDescription:"Embr Voice")
        window = NSWindow(contentRect:NSMakeRect(0,0,480,482),styleMask:[.titled,.closable,.miniaturizable,.fullSizeContentView],backing:.buffered,defer:false)
        window.title = "Embr Voice"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.backgroundColor = NSColor(white:0.105,alpha:1)
        func place(_ v:NSView,_ x:CGFloat,_ y:CGFloat,_ w:CGFloat,_ h:CGFloat) {
            v.frame = NSMakeRect(x,y,w,h)
            window.contentView!.addSubview(v)
        }
        let mark = NSImageView(image:NSImage(systemSymbolName:"waveform",accessibilityDescription:nil)!)
        mark.contentTintColor = orange
        mark.symbolConfiguration = .init(pointSize:34,weight:.medium)
        place(mark,210,404,60,44)
        place(label("Embr Voice",28,true),30,360,420,38)
        let shortcut = label("⌃ Control   +   ⌥ Option   +   Space",15,true)
        shortcut.textColor = orange
        place(shortcut,24,322,432,26)
        hint.stringValue = "Press the shortcut once to start and again to stop.\nYour transcript replaces the clipboard."
        place(hint,24,263,432,48)
        action.title = "Start dictation"
        action.bezelStyle = .rounded
        action.controlSize = .large
        action.bezelColor = orange
        action.target = self
        action.action = #selector(toggle)
        place(action,132,209,216,46)
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.wantsLayer = true
        scroll.layer?.cornerRadius = 12
        place(scroll,28,92,424,103)
        preview.frame = scroll.contentView.bounds
        preview.autoresizingMask = [.width]
        preview.textContainer?.widthTracksTextView = true
        preview.isEditable = false
        preview.backgroundColor = NSColor(white:0.16,alpha:1)
        preview.font = .systemFont(ofSize:16)
        preview.textContainerInset = NSMakeSize(10,10)
        preview.string = "Your words will appear here."
        scroll.documentView = preview
        paste.target = self
        paste.action = #selector(allowPaste)
        paste.state = AXIsProcessTrusted() ? .on : .off
        place(paste,30,50,286,30)
        place(NSButton(title:"Copy",target:self,action:#selector(copyText)),348,48,106,32)
        place(label("English (US)   •   On-device speech   •   0.1 beta",12),20,14,440,24)
        pill = NSPanel(contentRect:NSMakeRect(0,0,248,44),styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        pill.isOpaque = false
        pill.backgroundColor = .clear
        pill.level = .floating
        pill.hidesOnDeactivate = false
        pill.ignoresMouseEvents = true
        pill.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary]
        let bg = pill.contentView!
        bg.wantsLayer = true
        bg.layer?.cornerRadius = 22
        bg.layer?.backgroundColor = NSColor(white:0.09,alpha:0.97).cgColor
        badge.frame = NSMakeRect(0,11,248,22)
        badge.textColor = orange
        bg.addSubview(badge)
        var e = EventTypeSpec(eventClass:OSType(kEventClassKeyboard),eventKind:UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _,_,user in
            guard let user else { return OSStatus(eventNotHandledErr) }
            Unmanaged<Voice>.fromOpaque(user).takeUnretainedValue().toggle()
            return noErr
        },1,&e,Unmanaged.passUnretained(self).toOpaque(),nil)
        if RegisterEventHotKey(UInt32(kVK_Space),UInt32(controlKey | optionKey),EventHotKeyID(signature:0x454D4252,id:1),GetApplicationEventTarget(),0,&hot) != noErr {
            shortcut.stringValue = "Shortcut unavailable • use the button or menu bar"
        }
        window.center()
        show()
    }
    @objc func show() {
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps:true)
    }
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool)->Bool { show(); return true }
    @objc func allowPaste() {
        if paste.state == .on && !AXIsProcessTrusted() {
            _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt":true] as CFDictionary)
            hint.stringValue = "Allow Embr Voice in Privacy & Security → Accessibility.\nUntil then, use ⌘V to paste."
        }
    }
    func clipboard(_ s:String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s,forType:.string)
    }
    @objc func copyText() {
        guard !latest.isEmpty else { return }
        clipboard(latest)
        hint.stringValue = "Copied. Press ⌘V to paste."
    }
    func toast(_ text:String) {
        badge.stringValue = text
        if let r = NSScreen.main?.visibleFrame { pill.setFrameOrigin(NSMakePoint(r.midX-124,r.minY+26)) }
        pill.orderFrontRegardless()
    }
    @objc func toggle() {
        if phase == .recording { stop(); return }
        guard phase == .ready else { return }
        let id = UUID()
        session = id
        phase = .asking
        target = NSWorkspace.shared.frontmostApplication?.processIdentifier
        hint.stringValue = "Checking microphone and speech permissions…"
        AVCaptureDevice.requestAccess(for:.audio) { ok in
            DispatchQueue.main.async {
                guard ok else { self.finish("Enable Microphone in System Settings → Privacy & Security."); return }
                SFSpeechRecognizer.requestAuthorization { auth in
                    DispatchQueue.main.async {
                        guard auth == .authorized else { self.finish("Enable Speech Recognition in Privacy & Security."); return }
                        self.start(id)
                    }
                }
            }
        }
    }
    func start(_ id:UUID) {
        guard let recognizer = SFSpeechRecognizer(locale:Locale(identifier:"en-US")), recognizer.supportsOnDeviceRecognition else {
            finish("US English on-device speech unavailable. Enable English (US) Dictation in Keyboard settings and retry."); return
        }
        speech = recognizer
        let audio = AVAudioEngine()
        let node = audio.inputNode
        let format = node.outputFormat(forBus:0)
        guard format.sampleRate > 0 && format.channelCount > 0 else { finish("Connect a microphone and try again."); return }
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.requiresOnDeviceRecognition = true
        req.shouldReportPartialResults = true
        req.addsPunctuation = true
        node.installTap(onBus:0,bufferSize:1024,format:format) { buffer,_ in req.append(buffer) }
        engine = audio
        request = req
        do { try audio.start() } catch { finish(error.localizedDescription); return }
        phase = .recording
        latest = ""
        preview.string = ""
        action.title = "Stop dictation"
        toggleItem.title = action.title
        status.button?.contentTintColor = orange
        hint.stringValue = "Listening… Press the shortcut or Stop when done.\nRecord up to 55 seconds."
        toast("●   Listening   ·   ⌃⌥Space to stop")
        task = recognizer.recognitionTask(with:req) { result,error in
            DispatchQueue.main.async {
                guard self.session == id else { return }
                if let result {
                    self.latest = result.bestTranscription.formattedString.trimmingCharacters(in:.whitespacesAndNewlines)
                    self.preview.string = self.latest
                    self.preview.scrollToEndOfDocument(nil)
                    if result.isFinal { self.finish(nil); return }
                }
                if let error { self.finish(error.localizedDescription) }
            }
        }
        timer = Timer.scheduledTimer(withTimeInterval:55,repeats:false) { _ in self.stop() }
    }
    func closeMic() {
        engine?.stop()
        engine?.inputNode.removeTap(onBus:0)
        engine = nil
        request?.endAudio()
        request = nil
        timer?.invalidate()
    }
    func stop() {
        guard phase == .recording else { return }
        phase = .finishing
        closeMic()
        toast("Finishing…")
        hint.stringValue = "Finishing transcription…"
        timer = Timer.scheduledTimer(withTimeInterval:5,repeats:false) { _ in self.finish("Timed out. Review the text and use Copy.") }
    }
    func finish(_ error:String?) {
        session = UUID()
        closeMic()
        task?.cancel()
        task = nil
        speech = nil
        phase = .ready
        status.button?.contentTintColor = nil
        action.title = "Start dictation"
        toggleItem.title = action.title
        if let message = error ?? (latest.isEmpty ? "No speech detected. Try again." : nil) {
            pill.orderOut(nil)
            show()
            hint.stringValue = message
            return
        }
        clipboard(latest)
        var message = "Copied   ·   ⌘V to paste"
        if paste.state == .on, AXIsProcessTrusted(), let pid = target, pid != ProcessInfo.processInfo.processIdentifier,
           NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
           let down = CGEvent(keyboardEventSource:nil,virtualKey:9,keyDown:true),
           let up = CGEvent(keyboardEventSource:nil,virtualKey:9,keyDown:false) {
            down.flags = .maskCommand
            up.flags = .maskCommand
            down.postToPid(pid)
            up.postToPid(pid)
            message = "Paste sent   ·   Text copied"
        }
        hint.stringValue = message
        toast(message)
        let id = session
        DispatchQueue.main.asyncAfter(deadline:.now()+2) { if self.session == id { self.pill.orderOut(nil) } }
    }
}
let app = NSApplication.shared
let delegate = Voice()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
