import UIKit

/// Names the phone to subscription providers (x-hwid and the like) before a fetch: panels that limit devices count
/// them by x-hwid. The vendor id is the same in the app and the tunnel, so the phone stays one device.
enum CoreDevice {
    static func set() {
        var u = utsname()
        uname(&u)
        let model = withUnsafeBytes(of: &u.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        Core.setDevice(id: UIDevice.current.identifierForVendor?.uuidString ?? "", system: "iOS", version: UIDevice.current.systemVersion, model: model)
    }
}
