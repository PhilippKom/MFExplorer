import Foundation
import IOKit
import IOKit.usb

/// Notices right away that an iPhone, iPad or iPod is plugged in. macOS sometimes needs up to a minute until
/// apps may talk to the device; until then the sidebar shows "iPhone – wird verbunden …". Reads only the name of the model.
final class USBWatcher {
    private var port: IONotificationPortRef?
    private var iterators: [io_iterator_t] = [0, 0]
    private var connected: [UInt64: String] = [:]
    private let onChange: () -> Void

    /// Models that are plugged in, e.g. ["iPhone"].
    var names: [String] { connected.values.sorted() }

    init(onChange: @escaping () -> Void) { self.onChange = onChange }

    func start() {
        guard port == nil, let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        self.port = port
        IONotificationPortSetDispatchQueue(port, .main)
        let me = Unmanaged.passUnretained(self).toOpaque()   // lives as long as the app
        let appeared: IOServiceMatchingCallback = { context, iterator in
            Unmanaged<USBWatcher>.fromOpaque(context!).takeUnretainedValue().update(iterator, isThere: true)
        }
        let gone: IOServiceMatchingCallback = { context, iterator in
            Unmanaged<USBWatcher>.fromOpaque(context!).takeUnretainedValue().update(iterator, isThere: false)
        }
        func matching() -> CFDictionary {
            let match = IOServiceMatching("IOUSBHostDevice") as NSMutableDictionary
            match["idVendor"] = 0x05AC   // Apple
            match["idProduct"] = "*"
            return match
        }
        if IOServiceAddMatchingNotification(port, kIOFirstMatchNotification, matching(), appeared, me, &iterators[0]) == KERN_SUCCESS {
            update(iterators[0], isThere: true)
        }
        if IOServiceAddMatchingNotification(port, kIOTerminatedNotification, matching(), gone, me, &iterators[1]) == KERN_SUCCESS {
            update(iterators[1], isThere: false)
        }
    }

    private func update(_ iterator: io_iterator_t, isThere: Bool) {
        let before = connected
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            var id: UInt64 = 0
            IORegistryEntryGetRegistryEntryID(service, &id)
            guard isThere else { connected[id] = nil; continue }
            let name = IORegistryEntryCreateCFProperty(service, "USB Product Name" as CFString, nil, 0)?.takeRetainedValue() as? String ?? ""
            if let model = ["iPhone", "iPad", "iPod"].first(where: { name.hasPrefix($0) }) { connected[id] = model }
        }
        if connected != before { onChange() }
    }
}
