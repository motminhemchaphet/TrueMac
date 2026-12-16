import Foundation
import AppKit
import CoreGraphics
import ColorSync
import IOKit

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
}

// MARK: - Display Manager Service

@MainActor
final class DisplayManagerService: ObservableObject {
    @Published private(set) var displays: [DisplayHardwareInfo] = []
    @Published var selectedDisplayID: CGDirectDisplayID = CGMainDisplayID()
    @Published var statusMessage: String = ""

    nonisolated(unsafe) private var screenObserver: NSObjectProtocol?

    var primaryDisplay: DisplayHardwareInfo? {
        displays.first(where: { $0.id == CGMainDisplayID() }) ?? displays.first
    }

    var selectedDisplay: DisplayHardwareInfo? {
        displays.first(where: { $0.id == selectedDisplayID }) ?? primaryDisplay
    }

    init() {
        refresh()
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
    }

    func refresh() {
        var displayCount: UInt32 = 0
        CGGetActiveDisplayList(0, nil, &displayCount)
        guard displayCount > 0 else {
            displays = []
            return
        }
        var activeIDs = [CGDirectDisplayID](repeating: 0, count: Int(displayCount))
        CGGetActiveDisplayList(displayCount, &activeIDs, &displayCount)

        let installedProfiles = fetchInstalledMonitorICCProfiles()
        var list: [DisplayHardwareInfo] = []

        for id in activeIDs {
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

        let uuidCF = CGDisplayCreateUUIDFromDisplayID(id).takeRetainedValue()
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

        return DisplayHardwareInfo(
            id: id,
            uuid: uuidStr,
            name: displayName,
            manufacturer: iomfb.manufacturer ?? vendorName(from: (slsInfo["DisplayVendorID"] as? Int) ?? Int(CGDisplayVendorNumber(id))),
            vendorID: (slsInfo["DisplayVendorID"] as? Int) ?? Int(CGDisplayVendorNumber(id)),
            productID: (slsInfo["DisplayProductID"] as? Int) ?? Int(CGDisplayModelNumber(id)),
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
           let match = cgModes.first(where: {
               $0.width == target.width &&
               $0.height == target.height &&
               $0.pixelWidth == target.pixelWidth &&
               $0.pixelHeight == target.pixelHeight &&
               abs(($0.refreshRate > 0 ? $0.refreshRate : 60.0) - target.refreshRate) < 0.5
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

    // MARK: - Switch ICC Color Profile (ColorSync Public API)
    func applyICCProfile(_ profile: DisplayICCProfile, to display: DisplayHardwareInfo) {
        let uuidCF = CGDisplayCreateUUIDFromDisplayID(display.id).takeRetainedValue()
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
        // Updates both user ByHost plist and system /Library/Preferences/com.apple.windowserver.displays.plist
        _ = writeWindowServerLinkDescription(
            displayUUID: display.uuid,
            pixelEncoding: format.pixelEncoding,
            bitDepth: format.bitDepth,
            range: format.dynamicRange,
            eotf: format.eotf
        )

        let pyScript = """
        import plistlib, os
        p = '/Library/Preferences/com.apple.windowserver.displays.plist'
        if os.path.exists(p):
            with open(p, 'rb') as f:
                d = plistlib.load(f)
            link = {'BitDepth': \(format.bitDepth), 'EOTF': \(format.eotf), 'PixelEncoding': \(format.pixelEncoding), 'Range': \(format.dynamicRange)}
            def patch(obj):
                if isinstance(obj, dict):
                    if obj.get('UUID') == '\(display.uuid)':
                        obj['LinkDescription'] = link
                    for v in obj.values():
                        patch(v)
                elif isinstance(obj, list):
                    for item in obj:
                        patch(item)
            patch(d)
            with open(p, 'wb') as f:
                plistlib.dump(d, f, fmt=plistlib.FMT_BINARY)
        """
        let escaped = pyScript.replacingOccurrences(of: "\"", with: "\\\"").replacingOccurrences(of: "\n", with: "\\n")
        let appleScript = "do shell script \"python3 -c \\\"\(escaped)\\\"\" with administrator privileges"
        var err: NSDictionary?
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

    private func setMonitorPanelHDR(displayID: CGDirectDisplayID, enableHDR: Bool) {
        guard dlopen("/System/Library/PrivateFrameworks/MonitorPanel.framework/MonitorPanel", RTLD_LAZY) != nil,
              let cls = NSClassFromString("MPDisplayMgr") as? NSObject.Type else { return }
        let mgr = cls.init()
        guard let mpDisplays = mgr.value(forKey: "displays") as? [NSObject] else { return }
        for d in mpDisplays {
            if let num = d.value(forKey: "displayID") as? UInt32, num == displayID {
                let sel = NSSelectorFromString("setPreferHDRModes:")
                if d.responds(to: sel) {
                    d.perform(sel, with: NSNumber(value: enableHDR))
                }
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

        var service = IOIteratorNext(iter)
        while service != 0 {
            defer {
                IOObjectRelease(service)
                service = IOIteratorNext(iter)
            }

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
