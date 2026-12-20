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
    let cloudItem = NSMenuItem(title:"OpenAI Smart Cleanup",action:#selector(toggleCloud),keyEquivalent:"")
    let rawItem = NSMenuItem(title:"Copy original transcript",action:#selector(copyRaw),keyEquivalent:"")
    var original = ""
    var mode = ""
    var cleaner:Task<Void,Never>?
    let feed = AudioFeed()
    var segment = UUID()
    var prefix = ""
    var queued:SFSpeechAudioBufferRecognitionRequest?
    var segmentStart = 0.0
    var lastUpdate = 0.0
    var configuring = false
    @objc func copyRaw() {
        if !original.isEmpty { clipboard(original); flash("Original copied") }
    }
    func setCloud(_ enabled:Bool) {
        cloudItem.state = enabled ? .on : .off
        UserDefaults.standard.set(enabled,forKey:"openaiCleanup")
    }
    @objc func toggleCloud() {
        if cloudItem.state == .on { setCloud(false); return }
        if Vault.read() == nil { configure(); return }
        setCloud(true)
    }
    @objc func configure() {
        guard phase == .ready else { return }
        configuring = true
        defer { configuring = false }
        let alert = NSAlert()
        alert.messageText = "OpenAI Smart Cleanup"
        alert.informativeText = "Save a key in macOS Keychain to enable cleanup. After you stop, transcripts of five words or more go to OpenAI for editing. Audio stays on your Mac. API charges apply. Turn this off for local cleanup."
        let field = NSSecureTextField(frame:NSMakeRect(0,0,320,26))
        field.placeholderString = "Paste OpenAI API key"
        alert.accessoryView = field
        alert.addButton(withTitle:"Save and Enable")
        alert.addButton(withTitle:"Cancel")
        alert.addButton(withTitle:"Remove Key")
        NSApp.activate(ignoringOtherApps:true)
        alert.window.initialFirstResponder = field
        let response = alert.runModal()
        let value = field.stringValue.trimmingCharacters(in:.whitespacesAndNewlines)
        field.stringValue = ""
        if response == .alertSecondButtonReturn { return }
        let enable = response == .alertFirstButtonReturn
        if enable && (!value.hasPrefix("sk-") || value.contains(where:{$0.isWhitespace})) {
            flash("Check the API key format"); return
        }
        guard Vault.save(enable ? value : "") else { flash("Keychain update failed"); return }
        setCloud(enable)
        flash(enable ? "OpenAI cleanup enabled" : "Key removed")
    }
    var window:NSWindow!
    var pill:NSPanel!
    let status = NSStatusBar.system.statusItem(withLength:NSStatusItem.variableLength)
    let action = NSButton()
    let hint = label("",14)
    let preview = NSTextView()
    let paste = NSButton(checkboxWithTitle:"Paste into the active app",target:nil,action:nil)
    let badge = label("",14,true)
    let tray = NSMenu()
    let cancelItem = NSMenuItem(title:"Discard recording",action:#selector(discard),keyEquivalent:"")
    let lastItem = NSMenuItem(title:"Copy last transcript",action:#selector(copyLast),keyEquivalent:"")
    let pasteItem = NSMenuItem(title:"Paste into the active app",action:#selector(togglePaste),keyEquivalent:"")
    var completed = ""
    var countdown:Timer?
    let toggleItem = NSMenuItem(title:"Start dictation",action:#selector(toggle),keyEquivalent:"")
    var hot:EventHotKeyRef?
    var engine:AVAudioEngine?
    var speech:SFSpeechRecognizer?
    var task:SFSpeechRecognitionTask?
    var timer:Timer?
    var target:pid_t?
    var phase = Phase.ready {
        didSet {
            cancelItem.isHidden = phase == .ready
            toggleItem.isEnabled = phase == .ready || phase == .recording
            lastItem.isEnabled = !completed.isEmpty && phase == .ready
            rawItem.isEnabled = phase == .ready && !original.isEmpty
            cloudItem.isEnabled = phase == .ready
            let icon:String
            switch phase {
            case .ready: icon = "waveform"
            case .asking: icon = "mic"
            case .recording: icon = "stop.circle.fill"
            case .finishing: icon = "ellipsis.circle"
            }
            status.button?.image = NSImage(systemSymbolName:icon,accessibilityDescription:phase == .recording ? "Stop dictation" : "Embr Voice")
            status.button?.toolTip = phase == .recording ? "Click to stop dictation" : "Embr Voice • Click to dictate • Right-click for options"
        }
    }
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
        edit.submenu?.addItem(withTitle:"Paste",action:#selector(NSText.paste(_:)),keyEquivalent:"v")
        toggleItem.target = self
        cloudItem.state = UserDefaults.standard.bool(forKey:"openaiCleanup") ? .on : .off
        rawItem.isEnabled = false
        tray.autoenablesItems = false
        tray.addItem(toggleItem)
        cancelItem.isHidden = true
        lastItem.isEnabled = false
        for item in [cancelItem,lastItem,rawItem,pasteItem,cloudItem] {
            item.target = self
            tray.addItem(item)
        }
        tray.addItem(.separator())
        tray.addItem(withTitle:"OpenAI API Key…",action:#selector(configure),keyEquivalent:"").target = self
        tray.addItem(withTitle:"Show Embr Voice",action:#selector(show),keyEquivalent:"").target = self
        tray.addItem(.separator())
        tray.addItem(withTitle:"Quit Embr Voice",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        if let button = status.button {
            button.target = self
            button.action = #selector(menuClick(_:))
            button.sendAction(on:[.leftMouseUp,.rightMouseUp])
            button.toolTip = "Embr Voice • Click to dictate • Right-click for options"
        }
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
        let enabled = UserDefaults.standard.object(forKey:"autoPaste") as? Bool ?? AXIsProcessTrusted()
        paste.state = enabled ? .on : .off
        pasteItem.state = paste.state
        place(paste,30,50,286,30)
        place(NSButton(title:"Copy",target:self,action:#selector(copyText)),348,48,106,32)
        place(label("English (US)   •   On-device speech   •   0.4 beta",12),20,14,440,24)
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
        toast("Embr Voice   ·   Ready in menu bar")
        DispatchQueue.main.asyncAfter(deadline:.now()+2) {
            if self.phase == .ready { self.pill.orderOut(nil) }
        }
    }
    @objc func menuClick(_ button:NSStatusBarButton) {
        if NSApp.currentEvent?.type == .rightMouseUp || NSApp.currentEvent?.modifierFlags.contains(.control) == true {
            tray.popUp(positioning:nil,at:NSPoint(x:0,y:button.bounds.minY),in:button)
        } else {
            toggle()
        }
    }
    @objc func show() {
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps:true)
    }
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool)->Bool { show(); return true }
    @objc func copyLast() {
        guard !completed.isEmpty, phase == .ready else { return }
        clipboard(completed)
        hint.stringValue = "Last completed transcript copied."
        flash("Last transcript copied")
    }
    func flash(_ text:String) {
        toast(text)
        let id = session
        DispatchQueue.main.asyncAfter(deadline:.now()+2) {
            if self.session == id && self.badge.stringValue == text { self.pill.orderOut(nil) }
        }
    }
    @objc func discard() {
        guard phase != .ready else { return }
        prefix = ""
        session = UUID()
        segment = UUID()
        cleaner?.cancel()
        cleaner = nil
        queued = nil
        closeMic()
        task?.cancel()
        task = nil
        speech = nil
        latest = completed
        preview.string = completed.isEmpty ? "Your words will appear here." : completed
        phase = .ready
        status.button?.contentTintColor = nil
        action.title = "Start dictation"
        toggleItem.title = action.title
        hint.stringValue = "Recording discarded. Clipboard unchanged."
        flash("Recording discarded")
    }
    @objc func togglePaste() {
        paste.state = paste.state == .on ? .off : .on
        allowPaste()
    }
    @objc func allowPaste() {
        pasteItem.state = paste.state
        UserDefaults.standard.set(paste.state == .on,forKey:"autoPaste")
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
        guard !configuring else { return }
        if phase == .recording { stop(); return }
        guard phase == .ready else { return }
        let id = UUID()
        session = id
        phase = .asking
        target = NSWorkspace.shared.frontmostApplication?.processIdentifier
        hint.stringValue = "Checking microphone and speech permissions…"
        AVCaptureDevice.requestAccess(for:.audio) { ok in
            DispatchQueue.main.async {
                guard self.session == id else { return }
                guard ok else { self.finish("Enable Microphone in System Settings → Privacy & Security."); return }
                SFSpeechRecognizer.requestAuthorization { auth in
                    DispatchQueue.main.async {
                        guard self.session == id else { return }
                        guard auth == .authorized else { self.finish("Enable Speech Recognition in Privacy & Security."); return }
                        self.start(id)
                    }
                }
            }
        }
    }
    func newRequest() -> SFSpeechAudioBufferRecognitionRequest {
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.requiresOnDeviceRecognition = true
        req.shouldReportPartialResults = true
        req.addsPunctuation = true
        req.contextualStrings = ["Embr Voice"]
        return req
    }
    func start(_ id:UUID) {
        guard let recognizer = SFSpeechRecognizer(locale:Locale(identifier:"en-US")), recognizer.supportsOnDeviceRecognition else {
            finish("Enable on-device English (US) Dictation in Keyboard settings and retry."); return
        }
        speech = recognizer
        let audio = AVAudioEngine()
        let node = audio.inputNode
        let format = node.outputFormat(forBus:0)
        guard format.sampleRate > 0 && format.channelCount > 0 else { finish("Connect a microphone and try again."); return }
        let req = newRequest()
        feed.swap(req)
        node.installTap(onBus:0,bufferSize:1024,format:format) { [feed] buffer,_ in feed.append(buffer) }
        engine = audio
        do { try audio.start() } catch { finish(error.localizedDescription); return }
        phase = .recording
        prefix = ""
        latest = ""
        preview.string = ""
        action.title = "Stop dictation"
        toggleItem.title = action.title
        status.button?.contentTintColor = orange
        hint.stringValue = "Listening… Press the shortcut or Stop when done."
        let start = ProcessInfo.processInfo.systemUptime
        toast("●   Listening   ·   0:00")
        listen(req)
        let clock = Timer(timeInterval:1,repeats:true) { [weak self] tick in
            guard let self, self.phase == .recording, self.session == id else { tick.invalidate(); return }
            let now = ProcessInfo.processInfo.systemUptime
            let elapsed = Int(now-start)
            self.badge.stringValue = String(format:"●   Listening   ·   %d:%02d",elapsed/60,elapsed%60)
            let age = now-self.segmentStart
            if self.queued == nil && (Segments.rotate(age:age,pause:now-self.lastUpdate)) {
                let next = self.newRequest()
                self.queued = next
                self.feed.swap(next)
                self.watchdog()
            }
        }
        countdown = clock
        RunLoop.main.add(clock,forMode:.common)
    }
    func listen(_ req:SFSpeechAudioBufferRecognitionRequest) {
        let token = UUID()
        segment = token
        segmentStart = ProcessInfo.processInfo.systemUptime
        lastUpdate = segmentStart
        task = speech?.recognitionTask(with:req) { result,error in
            DispatchQueue.main.async {
                guard self.segment == token else { return }
                if let result {
                    let text = result.bestTranscription.formattedString.trimmingCharacters(in:.whitespacesAndNewlines)
                    if !text.isEmpty {
                        self.lastUpdate = ProcessInfo.processInfo.systemUptime
                        self.latest = Segments.join(self.prefix,text)
                        self.preview.string = self.latest
                        self.preview.scrollToEndOfDocument(nil)
                    }
                    if result.isFinal { self.advance(); return }
                }
                if let error {
                    if self.queued != nil || self.phase == .finishing || (error as NSError).code == 1110 {
                        self.advance()
                    } else { self.finish(error.localizedDescription) }
                }
            }
        }
        if phase == .finishing { watchdog() }
    }
    func watchdog() {
        timer?.invalidate()
        let token = segment
        let wait = Timer(timeInterval:7,repeats:false) { [weak self] _ in
            guard let self, self.segment == token else { return }
            self.task?.cancel()
            self.advance()
        }
        timer = wait
        RunLoop.main.add(wait,forMode:.common)
    }
    func advance() {
        timer?.invalidate()
        segment = UUID()
        prefix = latest
        task = nil
        if let next = queued {
            queued = nil
            listen(next)
        } else if phase == .recording {
            let next = newRequest()
            feed.swap(next)
            listen(next)
        } else {
            guard !latest.isEmpty else { finish("No speech detected. Try again."); return }
            let id = session
            let raw = latest
            let cloud = cloudItem.state == .on
            toast("Cleaning up…")
            hint.stringValue = "Cleaning up…"
            cleaner = Task { @MainActor in
                let (text,source) = await Cleanup.run(raw,cloud:cloud)
                guard self.session == id, !Task.isCancelled else { return }
                self.original = raw
                self.latest = text
                self.mode = source
                self.preview.string = text
                self.finish(nil)
            }
        }
    }
    func closeMic() {
        engine?.stop()
        engine?.inputNode.removeTap(onBus:0)
        engine = nil
        feed.swap(nil)
        countdown?.invalidate()
        countdown = nil
        timer?.invalidate()
        timer = nil
    }
    func stop() {
        guard phase == .recording else { return }
        phase = .finishing
        closeMic()
        toast("Finishing…")
        hint.stringValue = "Finishing transcription…"
        watchdog()
    }
    func finish(_ error:String?) {
        prefix = ""
        session = UUID()
        segment = UUID()
        cleaner?.cancel()
        cleaner = nil
        queued = nil
        closeMic()
        task?.cancel()
        task = nil
        speech = nil
        if error == nil && !latest.isEmpty { completed = latest }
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
        hint.stringValue = mode + " • " + message
        flash(mode + " · Copied")
    }
}
let app = NSApplication.shared
let delegate = Voice()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
