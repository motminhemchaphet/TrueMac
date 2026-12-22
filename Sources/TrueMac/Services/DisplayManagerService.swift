import Foundation
import AppKit
import CoreGraphics
import ColorSync
import IOKit
import Carbon.HIToolbox

// MARK: - Display Data Models

struct DisplayResolutionMode: Identifiable, Hashable, Sendable {
    let id: String
    let modeNumber: Int32
    let ioDisplayModeID: Int32
    let width: Int
    let height: Int
    let pixelWidth: Int
    let pixelHeight: Int
    let refreshRate: Double
    let isHiDPI: Bool
    let isNative: Bool
    let bitsPerSample: Int
    let isCurrent: Bool

    var resolutionLabel: String { "\(width) × \(height)" }
    var pixelLabel: String { "\(pixelWidth) × \(pixelHeight)" }
    var refreshLabel: String {
        if abs(refreshRate.rounded() - refreshRate) < 0.05 {
            return "\(Int(refreshRate.rounded())) Hz"
        }
        return String(format: "%.2f Hz", refreshRate)
    }
    var scaleFactor: Double {
        width > 0 ? Double(pixelWidth) / Double(width) : 1.0
    }
}

struct DisplayColorFormatOption: Identifiable, Hashable, Sendable {
    let id: String
    let elementID: Int
    let pixelEncoding: Int      // 0=RGB, 1/4=YCbCr 4:4:4, 2/6=YCbCr 4:2:2, 3=YCbCr 4:2:0
    let bitDepth: Int           // 8, 10, 12
    let dynamicRange: Int       // 0=Limited, 1=Full (per LinkDescription/IOAV)
    let eotf: Int               // 0=SDR, 2=HDR10 (PQ), 3=HLG
    let colorimetry: Int
    let supportsDSC: Bool

    var encodingName: String {
        switch pixelEncoding {
        case 0: return "RGB"
        case 1, 4: return "YCbCr 4:4:4"
        case 2, 6: return "YCbCr 4:2:2"
        case 3: return "YCbCr 4:2:0"
        default: return "Format \(pixelEncoding)"
        }
    }

    var rangeName: String {
        dynamicRange == 1 ? "Full" : "Limited"
    }

    var eotfName: String {
        switch eotf {
        case 0: return "SDR"
        case 2: return "HDR10"
        case 3: return "HLG"
        default: return "EOTF \(eotf)"
        }
    }

    var colorimetryName: String {
        switch colorimetry {
        case 0: return "BT.601"
        case 1: return "BT.709"
        case 6, 7: return "BT.2020"
        case 9: return "P3"
        case 10: return "sRGB / Native"
        default: return "Std \(colorimetry)"
        }
    }

    var shortLabel: String {
        "\(encodingName) \(bitDepth)-bit \(rangeName)"
    }

    var fullLabel: String {
        "\(encodingName) • \(bitDepth)-bit • \(rangeName) • \(eotfName)"
    }
}

struct DisplayICCProfile: Identifiable, Hashable, Sendable {
    let id: String // URL string
    let name: String
    let url: URL
    let isFactory: Bool
}

struct BlackedOutDisplayInfo: Identifiable, Codable, Hashable, Sendable {
    let id: CGDirectDisplayID
    let uuid: String
    let name: String
    let specSummary: String
    let vendorID: Int
    let productID: Int
    let turnedOffAt: Date
}

struct DisplayHardwareInfo: Identifiable, Sendable {
    let id: CGDirectDisplayID
    var uuid: String
    var name: String
    var manufacturer: String
    var vendorID: Int
    var productID: Int
    var manufactureYear: Int
    var manufactureWeek: Int
    var isMain: Bool
    var isBuiltIn: Bool

    // Current Active Display Mode
    var currentWidth: Int
    var currentHeight: Int
    var currentPixelWidth: Int
    var currentPixelHeight: Int
    var nativePixelWidth: Int
    var nativePixelHeight: Int
    var currentRefreshRate: Double
    var isCurrentHiDPI: Bool
    var scaleFactor: Double
    var framebufferBitDepth: Int

    // Physical & Link Hardware Specs
    var physicalWidthMM: Int
    var physicalHeightMM: Int
    var diagonalInches: Double
    var nativePPI: Int
    var minRefreshRate: Int
    var maxRefreshRate: Int
    var supportsVRR: Bool
    var transportLabel: String
    var pixelClockMHz: Double
    var supportsHDR: Bool
    var isHDREnabled: Bool
    var edrHeadroom: Double

    // Color Profile & Encoding
    var activeICCProfileName: String
    var activeICCProfileURL: String
    var activeColorSpaceName: String
    var activePixelEncoding: String
    var activeBitDepth: Int
    var activeRangeName: String
    var activeColorFormatID: String?

    // Flexible HiDPI status
    var flexibleHiDPIEnabled: Bool
    var flexibleHiDPICount: Int

    // Available options for switching
    var modes: [DisplayResolutionMode]
    var colorFormats: [DisplayColorFormatOption]
    var iccProfiles: [DisplayICCProfile]

    var menuBarSummary: String {
        let dpiTag = isCurrentHiDPI ? "HiDPI" : "LoDPI"
        let hz = Int(currentRefreshRate.rounded())
        return "\(currentWidth)×\(currentHeight) \(dpiTag) \(hz)Hz • \(activePixelEncoding) \(activeBitDepth)b"
    }
}

// MARK: - Private SkyLight / CGS Bridge

private struct CGSDisplayModeDesc {
    var modeNumber: Int32 = 0
    var flags: UInt32 = 0
    var width: UInt32 = 0
    var height: UInt32 = 0
    var depth: UInt32 = 0
    var rowBytes: UInt32 = 0
    var bitsPerPixel: UInt32 = 0
    var bitsPerSample: UInt32 = 0
    var samplesPerPixel: UInt32 = 0
    var freq: UInt16 = 0
    var pad1: UInt16 = 0
    var rest: (
        UInt32, UInt32, UInt32, UInt32, UInt32, UInt32, UInt32, UInt32,
        UInt32, UInt32, UInt32, UInt32, UInt32, UInt32, UInt32, UInt32,
        UInt32, UInt32, UInt32, UInt32, UInt32, UInt32, UInt32, UInt32,
        UInt32, UInt32, UInt32, UInt32, UInt32, UInt32, UInt32, UInt32,
        UInt32, UInt32, UInt32, UInt32, UInt32, UInt32, UInt32, UInt32
    ) = (0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0)
}

@MainActor
private enum SkyLightBridge {
    private static let handle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)

    typealias CopyInfoFn = @convention(c) (CGDirectDisplayID) -> Unmanaged<CFDictionary>?
    typealias GetCurModeFn = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Int32>) -> Void
    typealias GetNumModesFn = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Int32>) -> Void
    typealias GetModeDescFn = @convention(c) (CGDirectDisplayID, Int32, UnsafeMutableRawPointer, Int32) -> Void
    typealias ConfigureModeFn = @convention(c) (CGDisplayConfigRef?, CGDirectDisplayID, Int32) -> CGError
    typealias ConfigureEnabledFn = @convention(c) (CGDisplayConfigRef?, CGDirectDisplayID, Bool) -> CGError
    typealias SupportsHDRFn = @convention(c) (CGDirectDisplayID) -> Bool
    typealias IsHDREnabledFn = @convention(c) (CGDirectDisplayID) -> Bool
    typealias GetHeadroomFn = @convention(c) (CGDirectDisplayID) -> Float

    static func copyDisplayInfo(_ id: CGDirectDisplayID) -> [String: Any] {
        guard let h = handle, let ptr = dlsym(h, "SLSCopyDisplayInfoDictionary") else { return [:] }
        let fn = unsafeBitCast(ptr, to: CopyInfoFn.self)
        return (fn(id)?.takeRetainedValue() as? [String: Any]) ?? [:]
    }

    static func currentModeDescription(_ id: CGDirectDisplayID) -> CGSDisplayModeDesc? {
        guard let h = handle,
              let curPtr = dlsym(h, "CGSGetCurrentDisplayMode"),
              let descPtr = dlsym(h, "CGSGetDisplayModeDescriptionOfLength") else { return nil }
        let getCur = unsafeBitCast(curPtr, to: GetCurModeFn.self)
        let getDesc = unsafeBitCast(descPtr, to: GetModeDescFn.self)
        var modeNum: Int32 = 0
        getCur(id, &modeNum)
        var desc = CGSDisplayModeDesc()
        getDesc(id, modeNum, &desc, Int32(MemoryLayout<CGSDisplayModeDesc>.size))
        return desc
    }

    static func allModeDescriptions(_ id: CGDirectDisplayID) -> [CGSDisplayModeDesc] {
        guard let h = handle,
              let numPtr = dlsym(h, "CGSGetNumberOfDisplayModes"),
              let descPtr = dlsym(h, "CGSGetDisplayModeDescriptionOfLength") else { return [] }
        let getNum = unsafeBitCast(numPtr, to: GetNumModesFn.self)
        let getDesc = unsafeBitCast(descPtr, to: GetModeDescFn.self)
        var count: Int32 = 0
        getNum(id, &count)
        var result: [CGSDisplayModeDesc] = []
        result.reserveCapacity(Int(count))
        for i in 0..<count {
            var d = CGSDisplayModeDesc()
            getDesc(id, i, &d, Int32(MemoryLayout<CGSDisplayModeDesc>.size))
            result.append(d)
        }
        return result
    }

    static func setDisplayModeNumber(_ id: CGDirectDisplayID, modeNumber: Int32) -> Bool {
        guard let h = handle, let ptr = dlsym(h, "CGSConfigureDisplayMode") else { return false }
        let fn = unsafeBitCast(ptr, to: ConfigureModeFn.self)
        var config: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&config) == .success else { return false }
        let err = fn(config, id, modeNumber)
        if err == .success {
            return CGCompleteDisplayConfiguration(config, .permanently) == .success
        }
        CGCancelDisplayConfiguration(config)
        return false
    }

    static func supportsHDR(_ id: CGDirectDisplayID) -> Bool {
        guard let h = handle, let ptr = dlsym(h, "SLSDisplaySupportsHDRMode") else { return false }
        return unsafeBitCast(ptr, to: SupportsHDRFn.self)(id)
    }

    static func isHDREnabled(_ id: CGDirectDisplayID) -> Bool {
        guard let h = handle, let ptr = dlsym(h, "SLSDisplayIsHDRModeEnabled") else { return false }
        return unsafeBitCast(ptr, to: IsHDREnabledFn.self)(id)
    }

    static func edrHeadroom(_ id: CGDirectDisplayID) -> Double {
        guard let h = handle, let ptr = dlsym(h, "SLSDisplayGetCurrentHeadroom") else { return 1.0 }
        return Double(unsafeBitCast(ptr, to: GetHeadroomFn.self)(id))
    }

    static func setDisplayEnabled(_ id: CGDirectDisplayID, enabled: Bool, permanent: Bool = false) -> Bool {
        guard let h = handle,
              let ptr = dlsym(h, "CGSConfigureDisplayEnabled") ?? dlsym(h, "SLSConfigureDisplayEnabled") else {
            return false
        }
        let fn = unsafeBitCast(ptr, to: ConfigureEnabledFn.self)
        var config: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&config) == .success else { return false }
        let err = fn(config, id, enabled)
        if err == .success {
            let option: CGConfigureOption = permanent ? .permanently : .forSession
            return CGCompleteDisplayConfiguration(config, option) == .success
        }
        CGCancelDisplayConfiguration(config)
        return false
    }
}

// MARK: - Display Manager Service

@MainActor
final class DisplayManagerService: ObservableObject {
    @Published private(set) var displays: [DisplayHardwareInfo] = []
    @Published private(set) var blackedOutDisplays: [BlackedOutDisplayInfo] = []
    @Published var selectedDisplayID: CGDirectDisplayID = CGMainDisplayID()
    @Published var statusMessage: String = ""
    @Published var keepBlackOutAfterRestart: Bool = UserDefaults.standard.bool(forKey: "truemac_keepBlackOutAfterRestart") {
        didSet {
            UserDefaults.standard.set(keepBlackOutAfterRestart, forKey: "truemac_keepBlackOutAfterRestart")
            if !keepBlackOutAfterRestart {
                UserDefaults.standard.removeObject(forKey: Self.persistedBlackOutKey)
            } else {
                savePersistedBlackOut()
            }
        }
    }

    nonisolated(unsafe) private var screenObserver: NSObjectProtocol?
    nonisolated(unsafe) private var hotKeyHandlerRef: EventHandlerRef?
    nonisolated(unsafe) private var hotKeyBlackOutRef: EventHotKeyRef?
    nonisolated(unsafe) private var hotKeyRestoreRef: EventHotKeyRef?

    private static let persistedBlackOutKey = "truemac_persisted_blackout_displays_v1"

    var primaryDisplay: DisplayHardwareInfo? {
        displays.first(where: { $0.id == CGMainDisplayID() }) ?? displays.first
    }

    var selectedDisplay: DisplayHardwareInfo? {
        displays.first(where: { $0.id == selectedDisplayID }) ?? primaryDisplay
    }

    var canSafelyTurnOffSelectedDisplay: Bool {
        displays.count > 1
    }

    init() {
        refresh()
        setupGlobalBlackOutHotKeys()
        applyPersistedBlackOutOnLaunchIfNeeded()
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refresh()
            }
        }
    }

    deinit {
        if let obs = screenObserver {
            NotificationCenter.default.removeObserver(obs)
        }
        if let hk = hotKeyBlackOutRef {
            UnregisterEventHotKey(hk)
        }
        if let hk = hotKeyRestoreRef {
            UnregisterEventHotKey(hk)
        }
        if let handler = hotKeyHandlerRef {
            RemoveEventHandler(handler)
        }
    }

    func refresh() {
        var displayCount: UInt32 = 0
        CGGetActiveDisplayList(0, nil, &displayCount)
        guard displayCount > 0 else {
            displays = []
            // Fail-safe: if all active displays disappeared while we have blacked-out displays,
            // immediately re-enable all online displays so the user is never locked out with 0 screens!
            if !blackedOutDisplays.isEmpty {
                turnAllDisplaysOn()
            }
            return
        }
        var activeIDs = [CGDirectDisplayID](repeating: 0, count: Int(displayCount))
        CGGetActiveDisplayList(displayCount, &activeIDs, &displayCount)

        let installedProfiles = fetchInstalledMonitorICCProfiles()
        var list: [DisplayHardwareInfo] = []

        for id in activeIDs.prefix(Int(displayCount)) where id != 0 {
            if let info = inspectDisplay(id: id, installedProfiles: installedProfiles) {
                list.append(info)
            }
        }

        displays = list
        if !list.contains(where: { $0.id == selectedDisplayID }), let first = list.first {
            selectedDisplayID = first.id
        }
    }

    // MARK: - Inspect Individual Display
    private func inspectDisplay(id: CGDirectDisplayID, installedProfiles: [DisplayICCProfile]) -> DisplayHardwareInfo? {
        let slsInfo = SkyLightBridge.copyDisplayInfo(id)
        let curCGMode = CGDisplayCopyDisplayMode(id)
        let curCGSDesc = SkyLightBridge.currentModeDescription(id)

        guard let uuidCF = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else {
            return nil
        }
        let uuidStr = (CFUUIDCreateString(kCFAllocatorDefault, uuidCF) as String?) ?? "\(id)"

        let screen = NSScreen.screens.first(where: {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID) == id
        })

        // Display name
        var displayName = screen?.localizedName ?? "Display \(id)"
        if let names = slsInfo["DisplayProductName"] as? [String: String],
           let enName = names["en_US"] ?? names.values.first, !enName.isEmpty {
            displayName = enName
        }

        // Dimensions & native pixel resolution
        let nativeW = (slsInfo["kCGDisplayPixelWidth"] as? Int) ?? curCGMode?.pixelWidth ?? Int(CGDisplayPixelsWide(id))
        let nativeH = (slsInfo["kCGDisplayPixelHeight"] as? Int) ?? curCGMode?.pixelHeight ?? Int(CGDisplayPixelsHigh(id))
        let curW = curCGMode?.width ?? Int(CGDisplayPixelsWide(id))
        let curH = curCGMode?.height ?? Int(CGDisplayPixelsHigh(id))
        let curPxW = curCGMode?.pixelWidth ?? curW
        let curPxH = curCGMode?.pixelHeight ?? curH
        let curHz = (curCGMode?.refreshRate ?? 0) > 0 ? (curCGMode?.refreshRate ?? 60) : Double(curCGSDesc?.freq ?? 60)
        let isHiDPI = curPxW > curW
        let scale = curW > 0 ? Double(curPxW) / Double(curW) : 1.0

        let physW = (slsInfo["DisplayHorizontalImageSize"] as? Int) ?? Int(CGDisplayScreenSize(id).width)
        let physH = (slsInfo["DisplayVerticalImageSize"] as? Int) ?? Int(CGDisplayScreenSize(id).height)
        let diagInches: Double = (physW > 0 && physH > 0)
            ? hypot(Double(physW), Double(physH)) / 25.4
            : 0
        let nativePPI: Int = (physW > 0 && nativeW > 0)
            ? Int((Double(nativeW) / (Double(physW) / 25.4)).rounded())
            : 0

        // IOKit IOMobileFramebufferShim inspection (matched via IODisplayLocation)
        let ioLocation = slsInfo["IODisplayLocation"] as? String
        let iomfb = inspectIOMFB(matchingLocation: ioLocation)

        // ColorSync active ICC profile
        let (activeProfileName, activeProfileURL, factoryProfiles) = inspectColorSync(uuid: uuidCF)
        var allProfiles = factoryProfiles
        for p in installedProfiles where !allProfiles.contains(where: { $0.url == p.url }) {
            allProfiles.append(p)
        }
        allProfiles.sort { lhs, rhs in
            if lhs.isFactory != rhs.isFactory { return lhs.isFactory }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }

        // Active ColorSpace & LinkDescription / BitDepth
        let cgColorSpace = CGDisplayCopyColorSpace(id)
        let colorSpaceName = (cgColorSpace.name as String?)?.replacingOccurrences(of: "kCGColorSpace", with: "") ?? activeProfileName
        let fbBitDepth = Int(curCGSDesc?.bitsPerSample ?? 8)

        // Read WindowServer LinkDescription override if configured, otherwise infer from hardware
        let linkOverride = readWindowServerLinkDescription(displayUUID: uuidStr)
        let activeEncodingCode = linkOverride?.pixelEncoding ?? ((slsInfo["IODisplayIsHDMISink"] as? Int == 1 && iomfb.defaultEncodingCode != nil) ? iomfb.defaultEncodingCode! : 0)
        let activeBitDepth = linkOverride?.bitDepth ?? (fbBitDepth > 0 ? fbBitDepth : 8)
        let activeRangeCode = linkOverride?.range ?? 1

        let activeEncodingName: String = {
            switch activeEncodingCode {
            case 0: return "RGB"
            case 1, 4: return "YCbCr 4:4:4"
            case 2, 6: return "YCbCr 4:2:2"
            case 3: return "YCbCr 4:2:0"
            default: return "RGB"
            }
        }()
        let activeRangeName = activeRangeCode == 1 ? "Full" : "Limited"

        // Enumerate all CGDisplayModes + match CGS modeNumber
        let modes = buildDisplayModes(
            displayID: id,
            currentCGMode: curCGMode,
            nativeW: nativeW,
            nativeH: nativeH,
            defaultBitsPerSample: fbBitDepth
        )

        // Determine matching colorFormatID
        let matchedFormat = iomfb.colorFormats.first(where: {
            $0.pixelEncoding == activeEncodingCode &&
            $0.bitDepth == activeBitDepth &&
            $0.dynamicRange == activeRangeCode &&
            $0.eotf == (SkyLightBridge.isHDREnabled(id) ? 2 : 0)
        }) ?? iomfb.colorFormats.first(where: {
            $0.pixelEncoding == activeEncodingCode && $0.bitDepth == activeBitDepth
        })

        let vendorIDVal = (slsInfo["DisplayVendorID"] as? Int) ?? Int(CGDisplayVendorNumber(id))
        let productIDVal = (slsInfo["DisplayProductID"] as? Int) ?? Int(CGDisplayModelNumber(id))
        let flexInfo = inspectFlexibleHiDPIStatus(vendorID: vendorIDVal, productID: productIDVal)

        return DisplayHardwareInfo(
            id: id,
            uuid: uuidStr,
            name: displayName,
            manufacturer: iomfb.manufacturer ?? vendorName(from: vendorIDVal),
            vendorID: vendorIDVal,
            productID: productIDVal,
            manufactureYear: (slsInfo["DisplayYearManufacture"] as? Int) ?? iomfb.year ?? 0,
            manufactureWeek: (slsInfo["DisplayWeekManufacture"] as? Int) ?? iomfb.week ?? 0,
            isMain: id == CGMainDisplayID(),
            isBuiltIn: CGDisplayIsBuiltin(id) != 0,
            currentWidth: curW,
            currentHeight: curH,
            currentPixelWidth: curPxW,
            currentPixelHeight: curPxH,
            nativePixelWidth: nativeW,
            nativePixelHeight: nativeH,
            currentRefreshRate: curHz,
            isCurrentHiDPI: isHiDPI,
            scaleFactor: scale,
            framebufferBitDepth: fbBitDepth,
            physicalWidthMM: physW,
            physicalHeightMM: physH,
            diagonalInches: diagInches,
            nativePPI: nativePPI,
            minRefreshRate: iomfb.minHz ?? 48,
            maxRefreshRate: iomfb.maxHz ?? Int(curHz.rounded()),
            supportsVRR: iomfb.supportsVRR,
            transportLabel: iomfb.transport ?? ((slsInfo["IODisplayIsHDMISink"] as? Int == 1) ? "HDMI" : (CGDisplayIsBuiltin(id) != 0 ? "Internal eDP" : "DisplayPort")),
            pixelClockMHz: iomfb.pixelClockMHz,
            supportsHDR: SkyLightBridge.supportsHDR(id),
            isHDREnabled: SkyLightBridge.isHDREnabled(id),
            edrHeadroom: SkyLightBridge.edrHeadroom(id),
            activeICCProfileName: activeProfileName,
            activeICCProfileURL: activeProfileURL,
            activeColorSpaceName: colorSpaceName,
            activePixelEncoding: activeEncodingName,
            activeBitDepth: activeBitDepth,
            activeRangeName: activeRangeName,
            activeColorFormatID: matchedFormat?.id,
            flexibleHiDPIEnabled: flexInfo.enabled,
            flexibleHiDPICount: flexInfo.count,
            modes: modes,
            colorFormats: iomfb.colorFormats,
            iccProfiles: allProfiles
        )
    }

    private func buildDisplayModes(
        displayID: CGDirectDisplayID,
        currentCGMode: CGDisplayMode?,
        nativeW: Int,
        nativeH: Int,
        defaultBitsPerSample: Int
    ) -> [DisplayResolutionMode] {
        let options = [kCGDisplayShowDuplicateLowResolutionModes: kCFBooleanTrue] as CFDictionary
        guard let cgModes = CGDisplayCopyAllDisplayModes(displayID, options) as? [CGDisplayMode] else {
            return []
        }

        let cgsDescs = SkyLightBridge.allModeDescriptions(displayID)
        var result: [DisplayResolutionMode] = []
        var seen = Set<String>()

        for m in cgModes {
            let w = m.width
            let h = m.height
            let pw = m.pixelWidth
            let ph = m.pixelHeight
            let hz = m.refreshRate > 0 ? m.refreshRate : 60.0
            let isHiDPI = pw > w
            let isNative = (pw == nativeW && ph == nativeH) && (w == nativeW && h == nativeH)
            let dedupKey = "\(w)x\(h)_\(pw)x\(ph)_\(Int((hz * 10).rounded()))"
            if seen.contains(dedupKey) { continue }
            seen.insert(dedupKey)

            let isCurrent: Bool
            if let cur = currentCGMode {
                isCurrent = cur.width == w && cur.height == h &&
                            cur.pixelWidth == pw && cur.pixelHeight == ph &&
                            abs((cur.refreshRate > 0 ? cur.refreshRate : 60.0) - hz) < 0.5
            } else {
                isCurrent = false
            }

            // Find matching CGS modeNumber for accurate switching
            let matchedCGS = cgsDescs.first(where: {
                Int($0.width) == w &&
                Int($0.height) == h &&
                abs(Double($0.freq) - hz) < 1.0 &&
                (($0.flags & 0x2000000) != 0) == isHiDPI
            })

            result.append(DisplayResolutionMode(
                id: dedupKey,
                modeNumber: matchedCGS?.modeNumber ?? -1,
                ioDisplayModeID: m.ioDisplayModeID,
                width: w,
                height: h,
                pixelWidth: pw,
                pixelHeight: ph,
                refreshRate: hz,
                isHiDPI: isHiDPI,
                isNative: isNative,
                bitsPerSample: Int(matchedCGS?.bitsPerSample ?? UInt32(defaultBitsPerSample)),
                isCurrent: isCurrent
            ))
        }

        // Sort: higher width first, HiDPI before LoDPI, higher refresh rate first
        return result.sorted { a, b in
            if a.width != b.width { return a.width > b.width }
            if a.height != b.height { return a.height > b.height }
            if a.isHiDPI != b.isHiDPI { return a.isHiDPI }
            return a.refreshRate > b.refreshRate
        }
    }

    // MARK: - Switch Resolution & Refresh Rate
    func applyMode(_ target: DisplayResolutionMode, to displayID: CGDirectDisplayID) {
        // First try official CGDisplaySetDisplayMode (matching ioDisplayModeID)
        let options = [kCGDisplayShowDuplicateLowResolutionModes: kCFBooleanTrue] as CFDictionary
        if let cgModes = CGDisplayCopyAllDisplayModes(displayID, options) as? [CGDisplayMode],
           let match = cgModes.first(where: { $0.ioDisplayModeID == target.ioDisplayModeID }) ?? cgModes.first(where: {
               $0.width == target.width &&
               $0.height == target.height &&
               $0.pixelWidth == target.pixelWidth &&
               $0.pixelHeight == target.pixelHeight &&
               abs(($0.refreshRate > 0 ? $0.refreshRate : 60.0) - target.refreshRate) < 0.25
           }) {
            var config: CGDisplayConfigRef?
            if CGBeginDisplayConfiguration(&config) == .success {
                if CGConfigureDisplayWithDisplayMode(config, displayID, match, nil) == .success,
                   CGCompleteDisplayConfiguration(config, .permanently) == .success {
                    statusMessage = "Đã chuyển: \(target.resolutionLabel) (\(target.isHiDPI ? "HiDPI" : "LoDPI")) @ \(target.refreshLabel)"
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                        self?.refresh()
                    }
                    return
                } else {
                    CGCancelDisplayConfiguration(config)
                }
            }
        }

        // Fallback to CGSConfigureDisplayMode
        if target.modeNumber >= 0 && SkyLightBridge.setDisplayModeNumber(displayID, modeNumber: target.modeNumber) {
            statusMessage = "Đã chuyển: \(target.resolutionLabel) (\(target.isHiDPI ? "HiDPI" : "LoDPI")) @ \(target.refreshLabel)"
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                self?.refresh()
            }
        } else {
            statusMessage = "Không thể chuyển sang chế độ \(target.resolutionLabel) @ \(target.refreshLabel)"
        }
    }

    func switchRefreshRate(_ hz: Double, for display: DisplayHardwareInfo) {
        if let match = display.modes.first(where: {
            $0.width == display.currentWidth &&
            $0.height == display.currentHeight &&
            $0.isHiDPI == display.isCurrentHiDPI &&
            abs($0.refreshRate - hz) < 0.5
        }) {
            applyMode(match, to: display.id)
        }
    }

    // MARK: - Flexible HiDPI (Sharp Retina Scaling Slider + Display Override Injection)

    /// Returns smooth Retina-scaled steps ordered from Larger Text (left) to More Space (right),
    /// matching the monitor's native aspect ratio so the UI Size Slider moves smoothly without distortion.
    func flexibleSliderSteps(for disp: DisplayHardwareInfo) -> [DisplayResolutionMode] {
        let nativeW = max(1, disp.nativePixelWidth)
        let nativeH = max(1, disp.nativePixelHeight)
        let nativeAspect = Double(nativeW) / Double(nativeH)

        // Group HiDPI modes by logical width x height (plus native 1x if native isn't already HiDPI)
        var bestBySize: [String: DisplayResolutionMode] = [:]
        for m in disp.modes {
            let ratio = Double(m.width) / Double(max(1, m.height))
            let aspectMatches = abs(ratio - nativeAspect) <= 0.16
            guard aspectMatches else { continue }
            guard m.isHiDPI || m.isNative else { continue }
            // Keep crisp practical scaling range (>= ~45% of native width)
            guard m.width >= max(800, Int(Double(nativeW) * 0.45)) else { continue }

            let key = "\(m.width)x\(m.height)_\(m.isHiDPI ? "H" : "N")"
            if let existing = bestBySize[key] {
                let curDelta = abs(m.refreshRate - disp.currentRefreshRate)
                let oldDelta = abs(existing.refreshRate - disp.currentRefreshRate)
                if curDelta < oldDelta || (abs(curDelta - oldDelta) < 0.1 && m.refreshRate > existing.refreshRate) {
                    bestBySize[key] = m
                }
            } else {
                bestBySize[key] = m
            }
        }

        // Prefer HiDPI over LoDPI if same logical widthxheight exists
        var dedupByLogical: [String: DisplayResolutionMode] = [:]
        for m in bestBySize.values {
            let key = "\(m.width)x\(m.height)"
            if let existing = dedupByLogical[key] {
                if m.isHiDPI && !existing.isHiDPI {
                    dedupByLogical[key] = m
                }
            } else {
                dedupByLogical[key] = m
            }
        }

        return dedupByLogical.values.sorted { lhs, rhs in
            if lhs.width != rhs.width { return lhs.width < rhs.width }
            return lhs.height < rhs.height
        }
    }

    func textZoomPercentage(for mode: DisplayResolutionMode, nativePixelWidth: Int) -> Int {
        guard mode.width > 0, nativePixelWidth > 0 else { return 100 }
        return Int((Double(nativePixelWidth) / Double(mode.width) * 100.0).rounded())
    }

    private func overridePaths(vendorID: Int, productID: Int) -> (dir: String, file: String) {
        let vHex = String(vendorID, radix: 16)
        let pHex = String(productID, radix: 16)
        let dir = "/Library/Displays/Contents/Resources/Overrides/DisplayVendorID-\(vHex)"
        return (dir, "\(dir)/DisplayProductID-\(pHex)")
    }

    private func inspectFlexibleHiDPIStatus(vendorID: Int, productID: Int) -> (enabled: Bool, count: Int) {
        let paths = overridePaths(vendorID: vendorID, productID: productID)
        guard let data = FileManager.default.contents(atPath: paths.file),
              let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let scales = dict["scale-resolutions"] as? [Data] else {
            return (false, 0)
        }
        return (true, scales.count)
    }

    /// Generates dense 2x HiDPI `scale-resolutions` entries matching the monitor's native aspect ratio
    /// (supporting 2K 1440p, Ultrawide 1080p/1440p, and 4K displays, just like BetterDisplay / S-Display).
    private func generateScaleResolutionDataEntries(nativeW: Int, nativeH: Int) -> [Data] {
        let safeW = max(1280, nativeW)
        let safeH = max(720, nativeH)
        let aspect = Double(safeH) / Double(safeW)

        // Generate ~81 to ~121 crisp HiDPI logical widths from 45% up to 100% of native panel width
        let minLogicalW = max(800, Int((Double(safeW) * 0.45 / 8.0).rounded()) * 8)
        let maxLogicalW = safeW
        let stepPx = safeW >= 3400 ? 16 : 16

        var logicalWidths: [Int] = []
        var w = minLogicalW
        while w <= maxLogicalW {
            logicalWidths.append(w)
            w += stepPx
        }

        // Guarantee landmark Retina widths are always included cleanly
        for landmark in [1024, 1280, 1440, 1600, 1680, 1792, 1920, 2048, 2240, 2304, 2560, 2880, 3008, 3200, 3360] {
            if landmark >= minLogicalW && landmark <= maxLogicalW && !logicalWidths.contains(landmark) {
                logicalWidths.append(landmark)
            }
        }
        logicalWidths = Array(Set(logicalWidths)).sorted()

        func encodeEntry(width: UInt32, height: UInt32, flags1: UInt32, flags2: UInt32) -> Data {
            var bytes = Data(capacity: 16)
            for val in [width, height, flags1, flags2] {
                var be = val.bigEndian
                withUnsafeBytes(of: &be) { bytes.append(contentsOf: $0) }
            }
            return bytes
        }

        var entries: [Data] = []
        for lw in logicalWidths {
            let lh = max(480, Int((Double(lw) * aspect).rounded() / 2.0) * 2)
            let backingW = lw * 2
            let backingH = lh * 2
            guard backingW <= 7680 && backingH <= 4320 else { continue }
            // Primary Retina HiDPI scale descriptor: macOS expects the 2x backing pixel dimensions!
            entries.append(encodeEntry(width: UInt32(backingW), height: UInt32(backingH), flags1: 0x00000001, flags2: 0x00200000))
        }
        return entries
    }

    func enableFlexibleHiDPI(for disp: DisplayHardwareInfo) {
        let paths = overridePaths(vendorID: disp.vendorID, productID: disp.productID)
        let entries = generateScaleResolutionDataEntries(nativeW: disp.nativePixelWidth, nativeH: disp.nativePixelHeight)

        let plistDict: [String: Any] = [
            "DisplayProductID": disp.productID,
            "DisplayVendorID": disp.vendorID,
            "DisplayProductName": "\(disp.name) (Flexible HiDPI)",
            "scale-resolutions": entries
        ]

        let tmpURL = FileManager.default.temporaryDirectory.appendingPathComponent("truemac-hidpi-\(disp.productID).plist")
        guard let outData = try? PropertyListSerialization.data(fromPropertyList: plistDict, format: .xml, options: 0) else {
            statusMessage = "Không thể tạo cấu hình Flexible HiDPI."
            return
        }
        do {
            try outData.write(to: tmpURL)
        } catch {
            statusMessage = "Không thể ghi tệp tạm Flexible HiDPI."
            return
        }

        let cmd = "mkdir -p '\(paths.dir)' && cp '\(tmpURL.path)' '\(paths.file)' && chmod 644 '\(paths.file)'"
        let escapedCmd = cmd.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let appleScript = "do shell script \"\(escapedCmd)\" with administrator privileges"
        var err: NSDictionary?
        NSApp.activate(ignoringOtherApps: true)
        if let script = NSAppleScript(source: appleScript) {
            script.executeAndReturnError(&err)
            try? FileManager.default.removeItem(at: tmpURL)
            if err == nil {
                refresh()
                // If an external display is adjustable and another screen exists, quick cycle helps reload overrides cleanly
                if !disp.isBuiltIn && displays.count > 1 {
                    statusMessage = "Đã bật Flexible HiDPI (+\(entries.count) kích cỡ Retina). Tắt/bật lại màn hình (BlackOut) hoặc rút cắm cáp để macOS nạp thêm độ phân giải mới!"
                } else {
                    statusMessage = "Đã bật Flexible HiDPI (+\(entries.count) kích cỡ Retina). Hãy Sleep/Wake hoặc đăng xuất để macOS nạp toàn bộ độ phân giải mới!"
                }
            } else {
                statusMessage = "Đã hủy cấp quyền Admin cho Flexible HiDPI."
            }
        }
    }

    func disableFlexibleHiDPI(for disp: DisplayHardwareInfo) {
        let paths = overridePaths(vendorID: disp.vendorID, productID: disp.productID)
        let cmd = "rm -f '\(paths.file)' && rmdir '\(paths.dir)' 2>/dev/null || true"
        let escapedCmd = cmd.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let appleScript = "do shell script \"\(escapedCmd)\" with administrator privileges"
        var err: NSDictionary?
        NSApp.activate(ignoringOtherApps: true)
        if let script = NSAppleScript(source: appleScript) {
            script.executeAndReturnError(&err)
            if err == nil {
                refresh()
                statusMessage = "Đã tắt Flexible HiDPI cho \(disp.name). Khởi động lại hoặc Sleep/Wake để trở về mặc định."
            } else {
                statusMessage = "Đã hủy cấp quyền Admin."
            }
        }
    }

    // MARK: - True BlackOut (Genuine Signal Disconnect via CGSConfigureDisplayEnabled + Safety Guard)

    func blackOutDisplay(_ display: DisplayHardwareInfo) {
        var activeCount: UInt32 = 0
        CGGetActiveDisplayList(0, nil, &activeCount)
        guard activeCount > 1 else {
            statusMessage = "Bảo vệ an toàn: Không thể tắt màn hình duy nhất đang hoạt động!"
            return
        }

        let record = BlackedOutDisplayInfo(
            id: display.id,
            uuid: display.uuid,
            name: display.name,
            specSummary: "\(display.currentWidth)×\(display.currentHeight) • \(Int(display.currentRefreshRate.rounded())) Hz",
            vendorID: display.vendorID,
            productID: display.productID,
            turnedOffAt: Date()
        )

        if SkyLightBridge.setDisplayEnabled(display.id, enabled: false, permanent: keepBlackOutAfterRestart) {
            blackedOutDisplays.removeAll { $0.id == display.id || $0.uuid == display.uuid }
            blackedOutDisplays.append(record)
            if keepBlackOutAfterRestart {
                savePersistedBlackOut()
            }
            statusMessage = "BlackOut: Đã ngắt tín hiệu hoàn toàn \(display.name) (0% tải GPU)."
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                self?.refresh()
            }
        } else {
            statusMessage = "Không thể ngắt tín hiệu màn hình \(display.name)."
        }
    }

    func blackOutDisplayUnderPointer() {
        var activeCount: UInt32 = 0
        CGGetActiveDisplayList(0, nil, &activeCount)
        guard activeCount > 1 else {
            statusMessage = "Bảo vệ an toàn: Không thể tắt màn hình duy nhất đang hoạt động!"
            return
        }

        let mouseLoc = NSEvent.mouseLocation
        let screenUnderCursor = NSScreen.screens.first(where: { $0.frame.contains(mouseLoc) }) ?? NSScreen.main
        if let screenID = screenUnderCursor?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
           let target = displays.first(where: { $0.id == screenID }) {
            blackOutDisplay(target)
        } else if let ext = displays.first(where: { !$0.isMain && !$0.isBuiltIn }) ?? displays.last {
            blackOutDisplay(ext)
        }
    }

    func restoreBlackedOutDisplay(_ info: BlackedOutDisplayInfo) {
        var ok = SkyLightBridge.setDisplayEnabled(info.id, enabled: true, permanent: true)

        if !ok {
            var count: UInt32 = 0
            CGGetOnlineDisplayList(0, nil, &count)
            if count > 0 {
                var online = [CGDirectDisplayID](repeating: 0, count: Int(count))
                CGGetOnlineDisplayList(count, &online, &count)
                for oid in online.prefix(Int(count)) where oid != 0 && CGDisplayIsActive(oid) == 0 {
                    let uid: String = {
                        guard let cf = CGDisplayCreateUUIDFromDisplayID(oid)?.takeRetainedValue() else { return "" }
                        return (CFUUIDCreateString(kCFAllocatorDefault, cf) as String?) ?? ""
                    }()
                    if (!uid.isEmpty && uid.caseInsensitiveCompare(info.uuid) == .orderedSame)
                        || (CGDisplayVendorNumber(oid) == UInt32(info.vendorID) && CGDisplayModelNumber(oid) == UInt32(info.productID)) {
                        ok = SkyLightBridge.setDisplayEnabled(oid, enabled: true, permanent: true)
                        if ok { break }
                    }
                }
            }
        }

        if ok {
            blackedOutDisplays.removeAll { $0.id == info.id || $0.uuid == info.uuid }
            if keepBlackOutAfterRestart {
                savePersistedBlackOut()
            }
            statusMessage = "Đã bật lại tín hiệu màn hình \(info.name)."
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
                self?.refresh()
            }
        } else {
            statusMessage = "Không thể đánh thức \(info.name) (kiểm tra kết nối cáp màn hình)."
        }
    }

    func dismissBlackedOutRecord(_ info: BlackedOutDisplayInfo) {
        // Safety: if the display is still online & disabled, re-enable it before removing tracking so it isn't orphaned blacked-out!
        var count: UInt32 = 0
        CGGetOnlineDisplayList(0, nil, &count)
        if count > 0 {
            var online = [CGDirectDisplayID](repeating: 0, count: Int(count))
            CGGetOnlineDisplayList(count, &online, &count)
            for oid in online.prefix(Int(count)) where oid != 0 && CGDisplayIsActive(oid) == 0 {
                let uid: String = {
                    guard let cf = CGDisplayCreateUUIDFromDisplayID(oid)?.takeRetainedValue() else { return "" }
                    return (CFUUIDCreateString(kCFAllocatorDefault, cf) as String?) ?? ""
                }()
                if oid == info.id || (!uid.isEmpty && uid.caseInsensitiveCompare(info.uuid) == .orderedSame) {
                    _ = SkyLightBridge.setDisplayEnabled(oid, enabled: true, permanent: true)
                }
            }
        }
        blackedOutDisplays.removeAll { $0.id == info.id || $0.uuid == info.uuid }
        if keepBlackOutAfterRestart {
            savePersistedBlackOut()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            self?.refresh()
        }
    }

    func turnAllDisplaysOn() {
        let saved = blackedOutDisplays
        for item in saved {
            _ = SkyLightBridge.setDisplayEnabled(item.id, enabled: true, permanent: true)
        }

        // Also sweep all online inactive displays just in case ID changed
        var count: UInt32 = 0
        CGGetOnlineDisplayList(0, nil, &count)
        if count > 0 {
            var online = [CGDirectDisplayID](repeating: 0, count: Int(count))
            CGGetOnlineDisplayList(count, &online, &count)
            for oid in online.prefix(Int(count)) where oid != 0 && CGDisplayIsActive(oid) == 0 {
                _ = SkyLightBridge.setDisplayEnabled(oid, enabled: true, permanent: true)
            }
        }

        blackedOutDisplays.removeAll()
        if keepBlackOutAfterRestart {
            savePersistedBlackOut()
        }
        statusMessage = "Đã bật lại tất cả màn hình!"
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
            self?.refresh()
        }
    }

    func restoreOnQuitIfNeeded() {
        guard !keepBlackOutAfterRestart && !blackedOutDisplays.isEmpty else { return }
        for item in blackedOutDisplays {
            _ = SkyLightBridge.setDisplayEnabled(item.id, enabled: true, permanent: true)
        }
        var count: UInt32 = 0
        CGGetOnlineDisplayList(0, nil, &count)
        if count > 0 {
            var online = [CGDirectDisplayID](repeating: 0, count: Int(count))
            CGGetOnlineDisplayList(count, &online, &count)
            for oid in online.prefix(Int(count)) where oid != 0 && CGDisplayIsActive(oid) == 0 {
                _ = SkyLightBridge.setDisplayEnabled(oid, enabled: true, permanent: true)
            }
        }
        blackedOutDisplays.removeAll()
    }

    private func savePersistedBlackOut() {
        if let data = try? JSONEncoder().encode(blackedOutDisplays) {
            UserDefaults.standard.set(data, forKey: Self.persistedBlackOutKey)
        }
    }

    private func applyPersistedBlackOutOnLaunchIfNeeded() {
        guard keepBlackOutAfterRestart,
              let data = UserDefaults.standard.data(forKey: Self.persistedBlackOutKey),
              let saved = try? JSONDecoder().decode([BlackedOutDisplayInfo].self, from: data),
              !saved.isEmpty else {
            return
        }

        blackedOutDisplays = saved
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            guard let self = self else { return }
            for item in saved {
                var activeCount: UInt32 = 0
                CGGetActiveDisplayList(0, nil, &activeCount)
                guard activeCount > 1 else { break }
                // Match strictly by Display UUID so two identical monitors never disable the wrong one!
                if let match = self.displays.first(where: {
                    $0.uuid.caseInsensitiveCompare(item.uuid) == .orderedSame
                }) {
                    _ = SkyLightBridge.setDisplayEnabled(match.id, enabled: false, permanent: true)
                }
            }
            self.refresh()
        }
    }

    // MARK: - Global Carbon Hotkeys for BlackOut (⌃⌥⌘B & ⌃⌥⌘0)

    private func setupGlobalBlackOutHotKeys() {
        var eventSpec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()

        InstallEventHandler(
            GetApplicationEventTarget(),
            { (_, eventRef, userData) -> OSStatus in
                guard let userData = userData, let eventRef = eventRef else { return noErr }
                var hkID = EventHotKeyID()
                let err = GetEventParameter(
                    eventRef,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hkID
                )
                guard err == noErr, hkID.signature == 0x544D_4450 else { return noErr }
                let mgr = Unmanaged<DisplayManagerService>.fromOpaque(userData).takeUnretainedValue()
                let idVal = hkID.id
                Task { @MainActor in
                    if idVal == 1 {
                        mgr.blackOutDisplayUnderPointer()
                    } else if idVal == 2 {
                        mgr.turnAllDisplaysOn()
                    }
                }
                return noErr
            },
            1,
            &eventSpec,
            selfPtr,
            &hotKeyHandlerRef
        )

        let modifiers: UInt32 = UInt32(controlKey | optionKey | cmdKey)
        let sig: OSType = 0x544D_4450 // 'TMDP'

        // Hotkey 1: Ctrl + Opt + Cmd + B -> BlackOut display under pointer
        let id1 = EventHotKeyID(signature: sig, id: 1)
        RegisterEventHotKey(UInt32(kVK_ANSI_B), modifiers, id1, GetApplicationEventTarget(), 0, &hotKeyBlackOutRef)

        // Hotkey 2: Ctrl + Opt + Cmd + 0 -> Turn All Displays On
        let id2 = EventHotKeyID(signature: sig, id: 2)
        RegisterEventHotKey(UInt32(kVK_ANSI_0), modifiers, id2, GetApplicationEventTarget(), 0, &hotKeyRestoreRef)
    }

    // MARK: - Switch ICC Color Profile (ColorSync Public API)
    func applyICCProfile(_ profile: DisplayICCProfile, to display: DisplayHardwareInfo) {
        guard let uuidCF = CGDisplayCreateUUIDFromDisplayID(display.id)?.takeRetainedValue() else {
            statusMessage = "Không thể đọc định danh màn hình."
            return
        }
        let deviceClass = "mntr" as CFString

        // Find active profile scope key (e.g. "HDMI HD" or "1")
        var profileKey: String = "1"
        if let info = ColorSyncDeviceCopyDeviceInfo(deviceClass, uuidCF)?.takeRetainedValue() as? [String: Any],
           let factory = info["FactoryProfiles"] as? [String: Any],
           let defaultID = factory["DeviceDefaultProfileID"] as? String {
            profileKey = defaultID
        }

        let dict = [profileKey: profile.url as CFURL] as CFDictionary
        let ok = ColorSyncDeviceSetCustomProfiles(deviceClass, uuidCF, dict)
        if ok {
            statusMessage = "Đã đổi Color Profile: \(profile.name)"
            refresh()
        } else {
            statusMessage = "Không thể áp dụng Color Profile: \(profile.name)"
        }
    }

    // MARK: - Switch Link Color Encoding (RGB / YCbCr / Bit Depth / Dynamic Range)
    func applyColorFormat(_ format: DisplayColorFormatOption, to display: DisplayHardwareInfo) {
        // 1. Apply HDR preference via MonitorPanel if EOTF changed
        if format.eotf == 2 || format.eotf == 0 {
            setMonitorPanelHDR(displayID: display.id, enableHDR: format.eotf == 2)
        }

        // 2. Write WindowServer LinkDescription preference for this display UUID
        let saved = writeWindowServerLinkDescription(
            displayUUID: display.uuid,
            pixelEncoding: format.pixelEncoding,
            bitDepth: format.bitDepth,
            range: format.dynamicRange,
            eotf: format.eotf
        )

        // 3. Re-apply current display mode to trigger link reconfiguration
        if let currentMode = display.modes.first(where: { $0.isCurrent }) {
            let altMode = display.modes.first(where: { !$0.isCurrent && $0.width == currentMode.width && $0.height == currentMode.height })
            if let alt = altMode {
                // Quick toggle helps WindowServer reload LinkDescription on some monitors
                applyMode(alt, to: display.id)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                    self?.applyMode(currentMode, to: display.id)
                }
            }
        }

        if saved {
            statusMessage = "Đã lưu Link Format: \(format.shortLabel). Nếu màn hình chưa đổi tín hiệu ngay, hãy tắt/bật lại màn hình hoặc sleep 2 giây."
        } else {
            statusMessage = "Đã gửi yêu cầu đổi \(format.shortLabel). Lưu ý: ghi cấu hình WindowServer toàn hệ thống có thể cần quyền Admin."
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            self?.refresh()
        }
    }

    func applyColorFormatWithAdmin(_ format: DisplayColorFormatOption, to display: DisplayHardwareInfo) {
        // Updates both user ByHost plist and system /Library/Preferences/com.apple.windowserver.displays.plist natively in Swift (no python3 / CLT needed!)
        _ = writeWindowServerLinkDescription(
            displayUUID: display.uuid,
            pixelEncoding: format.pixelEncoding,
            bitDepth: format.bitDepth,
            range: format.dynamicRange,
            eotf: format.eotf
        )

        let sysPlistPath = "/Library/Preferences/com.apple.windowserver.displays.plist"
        let linkDict: [String: Any] = [
            "BitDepth": format.bitDepth,
            "EOTF": format.eotf,
            "PixelEncoding": format.pixelEncoding,
            "Range": format.dynamicRange
        ]
        guard let data = FileManager.default.contents(atPath: sysPlistPath),
              let raw = try? PropertyListSerialization.propertyList(from: data, options: .mutableContainersAndLeaves, format: nil) else {
            statusMessage = "Chưa tìm thấy tệp cấu hình WindowServer toàn hệ thống."
            return
        }
        var modified = false
        let patched = patchLinkDescription(in: raw, uuid: display.uuid, linkDict: linkDict, modified: &modified)
        guard modified,
              let outData = try? PropertyListSerialization.data(fromPropertyList: patched, format: .binary, options: 0) else {
            statusMessage = "Không tìm thấy mục cấu hình UUID màn hình trong WindowServer plist."
            return
        }

        let tmpURL = FileManager.default.temporaryDirectory.appendingPathComponent("truemac-ws-\(UUID().uuidString).plist")
        do {
            try outData.write(to: tmpURL, options: .atomic)
        } catch {
            statusMessage = "Không thể tạo tệp cấu hình tạm."
            return
        }
        defer { try? FileManager.default.removeItem(at: tmpURL) }

        let qTmp = "'" + tmpURL.path.replacingOccurrences(of: "'", with: "'\\''") + "'"
        let cmd = "cp \(qTmp) '/Library/Preferences/com.apple.windowserver.displays.plist' && chmod 644 '/Library/Preferences/com.apple.windowserver.displays.plist'"
        let escapedCmd = cmd.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let appleScript = "do shell script \"\(escapedCmd)\" with administrator privileges"
        var err: NSDictionary?
        NSApp.activate(ignoringOtherApps: true)
        if let script = NSAppleScript(source: appleScript) {
            script.executeAndReturnError(&err)
            if err == nil {
                statusMessage = "Đã ghi LinkDescription (\(format.shortLabel)) vào WindowServer! Hãy rút/cắm lại cáp hoặc Sleep/Wake để áp dụng tín hiệu."
            } else {
                statusMessage = "Đã hủy cấp quyền Admin."
            }
        }
        refresh()
    }

    private static let monitorPanelLoaded: Bool = {
        dlopen("/System/Library/PrivateFrameworks/MonitorPanel.framework/MonitorPanel", RTLD_LAZY) != nil
    }()

    private func setMonitorPanelHDR(displayID: CGDirectDisplayID, enableHDR: Bool) {
        guard Self.monitorPanelLoaded,
              let cls = NSClassFromString("MPDisplayMgr") as? NSObject.Type else { return }
        let mgr = cls.init()
        guard let mpDisplays = mgr.value(forKey: "displays") as? [NSObject] else { return }
        let sel = NSSelectorFromString("setPreferHDRModes:")
        typealias SetHDRImp = @convention(c) (AnyObject, Selector, Bool) -> Void
        for d in mpDisplays {
            if let num = d.value(forKey: "displayID") as? UInt32, num == displayID, d.responds(to: sel) {
                let imp = d.method(for: sel)
                let fn = unsafeBitCast(imp, to: SetHDRImp.self)
                fn(d, sel, enableHDR)
            }
        }
    }

    // MARK: - WindowServer LinkDescription Plist Helpers
    private struct LinkDesc {
        var pixelEncoding: Int
        var bitDepth: Int
        var range: Int
        var eotf: Int
    }

    private func candidateDisplayPlistPaths() -> [String] {
        var paths: [String] = []
        let byHostDir = NSHomeDirectory() + "/Library/Preferences/ByHost"
        if let files = try? FileManager.default.contentsOfDirectory(atPath: byHostDir) {
            for f in files where f.hasPrefix("com.apple.windowserver.displays") && f.hasSuffix(".plist") {
                paths.append(byHostDir + "/" + f)
            }
        }
        paths.append("/Library/Preferences/com.apple.windowserver.displays.plist")
        return paths
    }

    private func readWindowServerLinkDescription(displayUUID: String) -> LinkDesc? {
        for path in candidateDisplayPlistPaths() {
            guard let data = FileManager.default.contents(atPath: path),
                  let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) else {
                continue
            }
            if let found = findLinkDescription(in: plist, matchingUUID: displayUUID) {
                return found
            }
        }
        return nil
    }

    private func findLinkDescription(in obj: Any, matchingUUID uuid: String) -> LinkDesc? {
        if let dict = obj as? [String: Any] {
            if let u = dict["UUID"] as? String, u.caseInsensitiveCompare(uuid) == .orderedSame,
               let ld = dict["LinkDescription"] as? [String: Any] {
                let enc = (ld["PixelEncoding"] as? Int) ?? 0
                let depth = (ld["BitDepth"] as? Int) ?? 8
                let range = (ld["Range"] as? Int) ?? 1
                let eotf = (ld["EOTF"] as? Int) ?? 0
                return LinkDesc(pixelEncoding: enc, bitDepth: depth, range: range, eotf: eotf)
            }
            for v in dict.values {
                if let res = findLinkDescription(in: v, matchingUUID: uuid) {
                    return res
                }
            }
        } else if let arr = obj as? [Any] {
            for item in arr {
                if let res = findLinkDescription(in: item, matchingUUID: uuid) {
                    return res
                }
            }
        }
        return nil
    }

    private func writeWindowServerLinkDescription(displayUUID: String, pixelEncoding: Int, bitDepth: Int, range: Int, eotf: Int) -> Bool {
        let byHostDir = NSHomeDirectory() + "/Library/Preferences/ByHost"
        guard let files = try? FileManager.default.contentsOfDirectory(atPath: byHostDir) else { return false }
        let targets = files.filter { $0.hasPrefix("com.apple.windowserver.displays") && $0.hasSuffix(".plist") }
        var wroteAny = false

        let linkDict: [String: Any] = [
            "BitDepth": bitDepth,
            "EOTF": eotf,
            "PixelEncoding": pixelEncoding,
            "Range": range
        ]

        for f in targets {
            let full = byHostDir + "/" + f
            guard let data = FileManager.default.contents(atPath: full),
                  let raw = try? PropertyListSerialization.propertyList(from: data, options: .mutableContainersAndLeaves, format: nil) else {
                continue
            }
            var modified = false
            let patched = patchLinkDescription(in: raw, uuid: displayUUID, linkDict: linkDict, modified: &modified)
            if modified,
               let outData = try? PropertyListSerialization.data(fromPropertyList: patched, format: .binary, options: 0) {
                try? outData.write(to: URL(fileURLWithPath: full))
                wroteAny = true
            }
        }
        return wroteAny
    }

    private func patchLinkDescription(in obj: Any, uuid: String, linkDict: [String: Any], modified: inout Bool) -> Any {
        if var dict = obj as? [String: Any] {
            if let u = dict["UUID"] as? String, u.caseInsensitiveCompare(uuid) == .orderedSame {
                dict["LinkDescription"] = linkDict
                modified = true
            }
            for (k, v) in dict {
                dict[k] = patchLinkDescription(in: v, uuid: uuid, linkDict: linkDict, modified: &modified)
            }
            return dict
        } else if var arr = obj as? [Any] {
            for i in 0..<arr.count {
                arr[i] = patchLinkDescription(in: arr[i], uuid: uuid, linkDict: linkDict, modified: &modified)
            }
            return arr
        }
        return obj
    }

    // MARK: - IOKit IOMobileFramebufferShim Inspector
    private struct IOMFBDetails {
        var manufacturer: String?
        var year: Int?
        var week: Int?
        var minHz: Int?
        var maxHz: Int?
        var supportsVRR: Bool = false
        var transport: String?
        var pixelClockMHz: Double = 0
        var defaultEncodingCode: Int?
        var colorFormats: [DisplayColorFormatOption] = []
    }

    private func inspectIOMFB(matchingLocation location: String?) -> IOMFBDetails {
        var details = IOMFBDetails()
        var iter: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOMobileFramebufferShim"), &iter) == KERN_SUCCESS else {
            return details
        }
        defer { IOObjectRelease(iter) }

        while case let service = IOIteratorNext(iter), service != 0 {
            defer { IOObjectRelease(service) }

            // Match IODisplayLocation if available
            if let loc = location {
                var pathBuf = [CChar](repeating: 0, count: 1024)
                if IORegistryEntryGetPath(service, kIOServicePlane, &pathBuf) == KERN_SUCCESS {
                    let entryPath = String(decoding: pathBuf.prefix(while: { $0 != 0 }).map(UInt8.init(bitPattern:)), as: UTF8.self)
                    if !loc.contains(entryPath) && !entryPath.contains(loc.replacingOccurrences(of: "IOService:", with: "")) {
                        continue
                    }
                }
            }

            // Ensure this node actually has DisplayAttributes or ColorElements
            let attrs = IORegistryEntryCreateCFProperty(service, "DisplayAttributes" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? [String: Any]
            let colorElems = IORegistryEntryCreateCFProperty(service, "ColorElements" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? [[String: Any]]
            if attrs == nil && colorElems == nil { continue }

            if let attrs = attrs {
                if let prod = attrs["ProductAttributes"] as? [String: Any] {
                    details.manufacturer = prod["ManufacturerID"] as? String
                    details.year = prod["YearOfManufacture"] as? Int
                    details.week = prod["WeekOfManufacture"] as? Int
                }
                details.minHz = attrs["MinimumRefreshRate"] as? Int
                details.maxHz = attrs["MaximumRefreshRate"] as? Int
                details.supportsVRR = (attrs["SupportsVariableRefreshRate"] as? Bool) ?? false
            }

            if let transport = IORegistryEntryCreateCFProperty(service, "Transport" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? [String: Any] {
                let up = transport["Upstream"] as? String
                let down = transport["Downstream"] as? String
                if let u = up, let d = down {
                    details.transport = (u == d) ? u : "\(u) → \(d)"
                } else {
                    details.transport = down ?? up
                }
            }

            if let clk = IORegistryEntryCreateCFProperty(service, "PixelClock" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? NSNumber {
                details.pixelClockMHz = clk.doubleValue / 1_000_000.0
            }

            if let colorElems = colorElems {
                var seen = Set<String>()
                var formats: [DisplayColorFormatOption] = []
                for elem in colorElems {
                    let enc = (elem["PixelEncoding"] as? Int) ?? 0
                    let depth = (elem["Depth"] as? Int) ?? 8
                    let range = (elem["DynamicRange"] as? Int) ?? 1
                    let eotf = (elem["EOTF"] as? Int) ?? 0
                    let colorimetry = (elem["Colorimetry"] as? Int) ?? 10
                    let elemID = (elem["ID"] as? Int) ?? 0
                    let dsc = ((elem["SupportsDSC"] as? Int) ?? 0) != 0

                    // Normalize duplicate colorimetry entries keeping cleanest per (enc, depth, range, eotf)
                    let key = "\(enc)_\(depth)_\(range)_\(eotf)"
                    if seen.contains(key) { continue }
                    seen.insert(key)

                    formats.append(DisplayColorFormatOption(
                        id: key,
                        elementID: elemID,
                        pixelEncoding: enc,
                        bitDepth: depth,
                        dynamicRange: range,
                        eotf: eotf,
                        colorimetry: colorimetry,
                        supportsDSC: dsc
                    ))
                }
                formats.sort { a, b in
                    if a.eotf != b.eotf { return a.eotf < b.eotf }
                    if a.pixelEncoding != b.pixelEncoding { return a.pixelEncoding < b.pixelEncoding }
                    if a.bitDepth != b.bitDepth { return a.bitDepth > b.bitDepth }
                    return a.dynamicRange > b.dynamicRange
                }
                details.colorFormats = formats
                details.defaultEncodingCode = formats.first?.pixelEncoding ?? 0
            }

            break
        }
        return details
    }

    // MARK: - ColorSync Profiles
    private func inspectColorSync(uuid: CFUUID) -> (activeName: String, activeURL: String, factoryProfiles: [DisplayICCProfile]) {
        let deviceClass = "mntr" as CFString
        guard let info = ColorSyncDeviceCopyDeviceInfo(deviceClass, uuid)?.takeRetainedValue() as? [String: Any] else {
            return ("System Default", "", [])
        }

        var activeURLStr = ""
        var activeName = "System Default"
        var factoryList: [DisplayICCProfile] = []

        var defaultKey = "1"
        if let factory = info["FactoryProfiles"] as? [String: Any] {
            if let def = factory["DeviceDefaultProfileID"] as? String {
                defaultKey = def
            }
            for (k, v) in factory where k != "DeviceDefaultProfileID" {
                if let entry = v as? [String: Any],
                   let url = entry["DeviceProfileURL"] as? URL {
                    let desc = (entry["DeviceModeDescription"] as? String) ?? url.deletingPathExtension().lastPathComponent
                    let label = "Factory: \(desc)"
                    factoryList.append(DisplayICCProfile(id: url.absoluteString, name: label, url: url, isFactory: true))
                    if k == defaultKey {
                        activeURLStr = url.absoluteString
                        activeName = profileDescription(at: url) ?? desc
                    }
                }
            }
        }

        if let custom = info["CustomProfiles"] as? [String: Any] {
            if let url = (custom[defaultKey] as? URL) ?? (custom.values.first as? URL) {
                activeURLStr = url.absoluteString
                activeName = profileDescription(at: url) ?? url.deletingPathExtension().lastPathComponent
            }
        }

        return (activeName, activeURLStr, factoryList)
    }

    private func fetchInstalledMonitorICCProfiles() -> [DisplayICCProfile] {
        final class Collector {
            var items: [DisplayICCProfile] = []
        }
        let collector = Collector()
        let unmanaged = Unmanaged.passUnretained(collector).toOpaque()

        ColorSyncIterateInstalledProfiles({ dict, ctx in
            guard let ctx = ctx,
                  let d = dict as? [String: Any],
                  let cls = d["com.apple.ColorSync.ProfileClass"] as? String,
                  cls == "mntr",
                  let url = d["com.apple.ColorSync.ProfileURL"] as? URL else {
                return true
            }
            let name = (d["com.apple.ColorSync.ProfileDescription"] as? String) ?? url.deletingPathExtension().lastPathComponent
            let target = Unmanaged<Collector>.fromOpaque(ctx).takeUnretainedValue()
            target.items.append(DisplayICCProfile(id: url.absoluteString, name: name, url: url, isFactory: false))
            return true
        }, nil, unmanaged, nil)

        return collector.items
    }

    private func profileDescription(at url: URL) -> String? {
        guard let profile = ColorSyncProfileCreateWithURL(url as CFURL, nil)?.takeRetainedValue() else {
            return nil
        }
        return ColorSyncProfileCopyDescriptionString(profile)?.takeRetainedValue() as String?
    }

    private func vendorName(from vendorID: Int) -> String {
        switch vendorID {
        case 0x0610: return "Apple"
        case 0x1E6D: return "LG"
        case 0x10AC: return "Dell"
        case 0x4C2D: return "Samsung"
        case 0x0469: return "ASUS"
        case 0x09D1: return "BenQ"
        case 0x38A3: return "NEC"
        case 0x4D10: return "Sharp"
        case 0x05E3: return "AOC"
        case 0x2A59: return "JRY"
        default: return String(format: "0x%04X", vendorID)
        }
    }
}
