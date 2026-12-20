import Foundation

final class Stub:URLProtocol {
    override class func canInit(with request:URLRequest) -> Bool { true }
    override class func canonicalRequest(for request:URLRequest) -> URLRequest { request }
    override func startLoading() {
        precondition(request.url?.path == "/v1/responses")
        let ok = request.value(forHTTPHeaderField:"Authorization") == "Bearer mock"
        let response = HTTPURLResponse(url:request.url!,statusCode:ok ? 200 : 401,httpVersion:nil,headerFields:nil)!
        client?.urlProtocol(self,didReceive:response,cacheStoragePolicy:.notAllowed)
        client?.urlProtocol(self,didLoad:Data(#"{"status":"completed","output":[{"content":[{"type":"output_text","text":"Meet me on Wednesday."}]}]}"#.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@main struct Tests {
    static func main() async {
        let source = "um, i like the the new design"
        precondition(Cleanup.local(source) == "I like the new design.")
        precondition(Cleanup.local("uh hello") == "uh hello")
        precondition(Cleanup.local("please quote um in this example") == "Please quote um in this example.")
        let long = Array(repeating:source,count:1200).joined(separator:". ")
        precondition(Cleanup.local(long) == String(repeating:"I like the new design. ",count:1200).trimmingCharacters(in:.whitespaces))
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [Stub.self]
        let client = URLSession(configuration:config)
        let raw = "meet me Tuesday wait Wednesday"
        let good = await Cleanup.run(raw,cloud:true,key:{"mock"},client:client)
        precondition(good.0 == "Meet me on Wednesday." && good.1 == "OpenAI")
        let bad = await Cleanup.run(raw,cloud:true,key:{"invalid"},client:client)
        precondition(bad.0 == Cleanup.local(raw) && bad.1.contains("401"))
        let offline = await Cleanup.run(raw,cloud:false,key:{fatalError()},client:client)
        precondition(offline.0 == Cleanup.local(raw))
        let short = await Cleanup.run("hello there",cloud:true,key:{fatalError()},client:client)
        precondition(short.0 == "hello there")
        precondition(Cleanup.parse(Data(#"{"status":"incomplete","output":[]}"#.utf8)) == nil)
        var age = 0
        var prefix = ""
        var current = ""
        for second in 1...240 {
            age += 1
            current = Segments.join(current,String(second))
            if Segments.rotate(age:Double(age),pause:second % 41 == 0 ? 1 : 0) {
                prefix = Segments.join(prefix,current)
                current = ""
                age = 0
            }
        }
        precondition(Segments.join(prefix,current) == (1...240).map(String.init).joined(separator:" "))
        precondition(Segments.rotate(age:48,pause:0) && !Segments.rotate(age:37,pause:3))
        print("Cleanup and simulated four-minute segment tests passed")
    }
}
