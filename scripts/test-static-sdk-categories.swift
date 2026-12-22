// Standalone consumer: no test host, private headers, or references to linker helpers.
import Foundation
import Sentry

private struct Check: Decodable {
    let cls: String
    let category: String
    let kind: String
    let name: String

    func passes() -> Bool {
        guard let type = objc_getClass(cls) as? AnyClass else { return false }
        if kind == "protocol" {
            guard let proto = objc_getProtocol(name) else { return false }
            return class_conformsToProtocol(type, proto)
        }

        let selector = sel_registerName(name)
        let method = kind == "+" ? class_getClassMethod(type, selector) : class_getInstanceMethod(type, selector)
        guard let method else { return false }

        // An inherited system implementation is not evidence that the SDK category linked.
        var image = Dl_info()
        let address = unsafeBitCast(method_getImplementation(method), to: UnsafeRawPointer.self)
        return dladdr(address, &image) != 0 && image.dli_fbase == #dsohandle
    }
}

private func checkGetters() -> Bool {
    let data = Data("probe".utf8) as NSData
    guard let stream = data.value(forKey: "asInputStream") as? InputStream,
          let path = ProcessInfo.processInfo.value(forKey: "processDirectoryPath") as? String,
          !path.isEmpty else { return false }

    stream.open()
    defer { stream.close() }
    var bytes = [UInt8](repeating: 0, count: 5)
    return stream.read(&bytes, maxLength: 5) == 5 && bytes == Array("probe".utf8)
}

print("SDK enabled:", SentrySDK.isEnabled)
private let checks = try JSONDecoder().decode([Check].self, from: Data(CommandLine.arguments[1].utf8))
private let missing = checks.filter { !$0.passes() }
for check in missing {
    print("Missing \(check.kind) \(check.cls)(\(check.category)) \(check.name)")
}
guard missing.isEmpty else { exit(1) }
guard checkGetters() else {
    print("Invalid NSData.asInputStream or NSProcessInfo.processDirectoryPath")
    exit(1)
}
print("Static SDK category checks passed")
