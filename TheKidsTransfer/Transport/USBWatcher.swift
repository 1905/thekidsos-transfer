import Foundation
import IOKit
import IOKit.usb

struct DetectedUSBTablet: Equatable, Sendable {
    let vendorID: Int
    let productID: Int
    let name: String
}

/// Watches macOS IOKit USB attach/detach notifications and identifies plugged-in
/// Android / TheKids OS tablets even while they are still in Charging-only mode,
/// while excluding non-tablet USB peripherals (SSDs, docks, hubs, HID security keys, webcams).
final class USBWatcher {
    static let androidVendorIDs: Set<Int> = [
        0x2717, // Xiaomi / Redmi
        0x18D1, // Google / Android generic / Onyx Boox
        0x2207, // Rockchip / Onyx Boox
        0x05C6, // Qualcomm
        0x0E8D, // MediaTek
        0x04E8, // Samsung
        0x17EF, // Lenovo
        0x2A70, // OnePlus
        0x22D9, // OPPO / Realme
        0x12D1, // Huawei
        0x2B4C, // Vivo
        0x1949, // Amazon / Fire
    ]

    /// USB interface classes that indicate an MTP/PTP or Android vendor-specific data/ADB endpoint.
    private static let tabletInterfaceClasses: Set<Int> = [
        0x06, // Still Imaging (PTP / MTP)
        0xFF, // Vendor Specific (Android ADB / MTP / OEM diag)
    ]

    private let queue = DispatchQueue(label: "com.thekidscomputer.transfer.usbwatcher")
    private let queueKey = DispatchSpecificKey<Void>()
    private var notifyPort: IONotificationPortRef?
    private var addedIterator: io_iterator_t = 0
    private var removedIterator: io_iterator_t = 0
    private var debounceWorkItem: DispatchWorkItem?
    private var onChange: (() -> Void)?

    init() {
        queue.setSpecific(key: queueKey, value: ())
    }

    func start(onChange: @escaping () -> Void) {
        queue.async { [weak self] in
            guard let self else { return }
            self.onChange = onChange
            self.setupNotifications()
        }
    }

    func stop() {
        let teardown = { [self] in
            debounceWorkItem?.cancel()
            debounceWorkItem = nil
            if addedIterator != 0 {
                IOObjectRelease(addedIterator)
                addedIterator = 0
            }
            if removedIterator != 0 {
                IOObjectRelease(removedIterator)
                removedIterator = 0
            }
            if let port = notifyPort {
                IONotificationPortDestroy(port)
                notifyPort = nil
            }
            onChange = nil
        }

        if DispatchQueue.getSpecific(key: queueKey) != nil {
            teardown()
        } else {
            queue.sync(execute: teardown)
        }
    }

    deinit {
        stop()
    }

    /// Pure classification helper so peripheral filtering is directly unit-testable.
    static func isEligibleTablet(
        deviceClass: Int?,
        interfaceClasses: [Int],
        vendorID: Int,
        vendorName: String,
        productName: String
    ) -> Bool {
        // Never treat USB hubs as tablets.
        if deviceClass == 0x09 { return false }

        let lower = "\(vendorName) \(productName)".lowercased()
        let nameLooksLikeTablet = lower.contains("redmi")
            || lower.contains("xiaomi")
            || lower.contains("boox")
            || lower.contains("onyx")
            || lower.contains("android")
            || lower.contains("thekids")
            || lower.contains("tablet")

        let vendorMatches = androidVendorIDs.contains(vendorID) || nameLooksLikeTablet
        guard vendorMatches else { return false }

        // If interfaces are enumerated, exclude purely non-tablet peripherals such as
        // Samsung T5/T7 SSDs (Mass Storage 0x08), Lenovo docks (Hub/Audio/HID/CDC),
        // Google Titan keys (HID 0x03 / SmartCard 0x0B), and webcams (Video 0x0E).
        if !interfaceClasses.isEmpty {
            return interfaceClasses.contains { tabletInterfaceClasses.contains($0) }
        }

        // Pure Charging-only Android tablets may expose zero active interfaces.
        return true
    }

    /// Scans IOKit USB registry for plugged-in Android/TheKids tablets.
    /// Does NOT claim or open any USB interface (safe to call while MTP is active).
    static func connectedAndroidTablets() -> [DetectedUSBTablet] {
        guard let matching = IOServiceMatching(kIOUSBDeviceClassName) else { return [] }
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else {
            return []
        }
        defer { IOObjectRelease(iterator) }

        var found: [DetectedUSBTablet] = []
        while true {
            let service = IOIteratorNext(iterator)
            if service == 0 { break }
            defer { IOObjectRelease(service) }

            guard let vid = intProperty(service, key: "idVendor"),
                  let pid = intProperty(service, key: "idProduct") else {
                continue
            }

            let deviceClass = intProperty(service, key: "bDeviceClass")
            let interfaceClasses = childInterfaceClasses(for: service)
            let productName = stringProperty(service, key: "USB Product Name")
                ?? stringProperty(service, key: "kUSBProductString")
                ?? ""
            let vendorName = stringProperty(service, key: "USB Vendor Name")
                ?? stringProperty(service, key: "kUSBVendorString")
                ?? ""

            guard isEligibleTablet(
                deviceClass: deviceClass,
                interfaceClasses: interfaceClasses,
                vendorID: vid,
                vendorName: vendorName,
                productName: productName
            ) else {
                continue
            }

            let display = productName.isEmpty
                ? (vendorName.isEmpty ? "TheKids Tablet" : "\(vendorName) Tablet")
                : productName
            found.append(DetectedUSBTablet(vendorID: vid, productID: pid, name: display))
        }
        return found
    }

    private func setupNotifications() {
        guard notifyPort == nil else { return }
        guard let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        notifyPort = port
        IONotificationPortSetDispatchQueue(port, queue)

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()

        if let addMatch = IOServiceMatching(kIOUSBDeviceClassName) {
            let kr = IOServiceAddMatchingNotification(
                port,
                kIOFirstMatchNotification,
                addMatch,
                usbNotificationCallback,
                selfPtr,
                &addedIterator
            )
            if kr == KERN_SUCCESS {
                drain(addedIterator)
            }
        }

        if let remMatch = IOServiceMatching(kIOUSBDeviceClassName) {
            let kr = IOServiceAddMatchingNotification(
                port,
                kIOTerminatedNotification,
                remMatch,
                usbNotificationCallback,
                selfPtr,
                &removedIterator
            )
            if kr == KERN_SUCCESS {
                drain(removedIterator)
            }
        }
    }

    fileprivate func handleIOKitEvent(_ iterator: io_iterator_t) {
        drain(iterator)
        debounceWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.onChange?()
        }
        debounceWorkItem = item
        queue.asyncAfter(deadline: .now() + 0.45, execute: item)
    }

    private func drain(_ iterator: io_iterator_t) {
        while true {
            let obj = IOIteratorNext(iterator)
            if obj == 0 { break }
            IOObjectRelease(obj)
        }
    }

    private static func childInterfaceClasses(for deviceService: io_registry_entry_t) -> [Int] {
        var childIter: io_iterator_t = 0
        guard IORegistryEntryGetChildIterator(deviceService, kIOServicePlane, &childIter) == KERN_SUCCESS else {
            return []
        }
        defer { IOObjectRelease(childIter) }

        var classes: [Int] = []
        while true {
            let child = IOIteratorNext(childIter)
            if child == 0 { break }
            defer { IOObjectRelease(child) }
            if let cls = intProperty(child, key: "bInterfaceClass") {
                classes.append(cls)
            }
        }
        return classes
    }

    private static func intProperty(_ service: io_registry_entry_t, key: String) -> Int? {
        guard let cf = IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() else {
            return nil
        }
        return (cf as? NSNumber)?.intValue
    }

    private static func stringProperty(_ service: io_registry_entry_t, key: String) -> String? {
        guard let cf = IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() else {
            return nil
        }
        return cf as? String
    }
}

private let usbNotificationCallback: IOServiceMatchingCallback = { refcon, iterator in
    guard let refcon = refcon else { return }
    let watcher = Unmanaged<USBWatcher>.fromOpaque(refcon).takeUnretainedValue()
    watcher.handleIOKitEvent(iterator)
}
