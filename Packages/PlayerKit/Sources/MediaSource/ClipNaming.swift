import Foundation

/// Camera file naming rules, used for grouping, sidecar lookup and capture date.
///
/// (guess) The exact patterns below come from public examples and forum posts, not
/// vendor documentation. They are confirmed or corrected with Suki's sample cards.
///  - Insta360: `VID_20250314_101500_00_012.insv`, proxy `LRV_20250314_101500_01_012.lrv`;
///    older split-lens models write `_00_` and `_10_` for the two lenses.
///  - DJI: `DJI_20250314101500_0012_D.OSV` (some firmwares omit the suffix).
public enum ClipNaming {
    public struct Insta360Name: Equatable, Sendable {
        public var prefix: String      // VID, LRV, PRO_VID, PRO_LRV, ...
        public var date: String        // yyyyMMdd
        public var time: String        // HHmmss
        public var lensField: String   // "00", "01", "10", ...
        public var sequence: String    // "012"
        public var fileExtension: String

        /// Key shared by every file of one recording (both lenses, proxy, sidecar).
        public var clipKey: String { "\(date)_\(time)_\(sequence)" }
    }

    public struct DJIName: Equatable, Sendable {
        public var timestamp: String   // yyyyMMddHHmmss
        public var sequence: String
        public var suffix: String?
        public var fileExtension: String
        public var clipKey: String { "\(timestamp)_\(sequence)" }
    }

    public static func parseInsta360(_ fileName: String) -> Insta360Name? {
        // Strip a double extension like .insv.pb first.
        var name = fileName
        var ext = ""
        if name.lowercased().hasSuffix(".insv.pb") {
            ext = "insv.pb"
            name = String(name.dropLast(8))
        } else if let dot = name.lastIndex(of: ".") {
            ext = String(name[name.index(after: dot)...])
            name = String(name[..<dot])
        }
        let parts = name.split(separator: "_").map(String.init)
        // Find the yyyyMMdd component, then expect time, lens, sequence after it.
        guard let dateIndex = parts.firstIndex(where: { $0.count == 8 && $0.allSatisfy(\.isNumber) }),
              parts.count >= dateIndex + 4 else { return nil }
        let time = parts[dateIndex + 1], lens = parts[dateIndex + 2], seq = parts[dateIndex + 3]
        guard dateIndex > 0, time.count == 6, time.allSatisfy(\.isNumber),
              lens.count == 2, lens.allSatisfy(\.isNumber), seq.allSatisfy(\.isNumber) else { return nil }
        let prefix = parts[..<dateIndex].joined(separator: "_")
        return Insta360Name(prefix: prefix, date: parts[dateIndex], time: time,
                            lensField: lens, sequence: seq, fileExtension: ext)
    }

    public static func parseDJI(_ fileName: String) -> DJIName? {
        guard let dot = fileName.lastIndex(of: ".") else { return nil }
        let ext = String(fileName[fileName.index(after: dot)...])
        let parts = fileName[..<dot].split(separator: "_").map(String.init)
        guard parts.count >= 3, parts[0].uppercased() == "DJI",
              parts[1].count == 14, parts[1].allSatisfy(\.isNumber),
              parts[2].allSatisfy(\.isNumber) else { return nil }
        return DJIName(timestamp: parts[1], sequence: parts[2],
                       suffix: parts.count > 3 ? parts[3] : nil, fileExtension: ext)
    }

    /// Capture date encoded in the filename, interpreted in the given time zone
    /// (cameras write local time with no zone).
    public static func captureDate(fromFileName fileName: String, timeZone: TimeZone = .current) -> Date? {
        let stamp: String
        if let i = parseInsta360(fileName) {
            stamp = i.date + i.time
        } else if let d = parseDJI(fileName) {
            stamp = d.timestamp
        } else {
            return nil
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let digits = Array(stamp)
        func num(_ r: Range<Int>) -> Int? { Int(String(digits[r])) }
        guard digits.count == 14,
              let y = num(0..<4), let mo = num(4..<6), let d = num(6..<8),
              let h = num(8..<10), let mi = num(10..<12), let s = num(12..<14) else { return nil }
        return calendar.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi, second: s))
    }

    /// Relative paths (from the clip's directory) where a sidecar may live, most likely first.
    public static func sidecarCandidates(for fileName: String, kind: SidecarKind) -> [String] {
        guard let n = parseInsta360(fileName) else { return [] }
        let isLower = n.fileExtension == n.fileExtension.lowercased()
        func ext(_ e: String) -> String { isLower ? e.lowercased() : e.uppercased() }
        switch kind {
        case .proxy:
            guard n.fileExtension.lowercased() == "insv" else { return [] }
            let lrvPrefix = n.prefix.replacingOccurrences(of: "VID", with: "LRV")
            return ["01", "00", n.lensField].uniqued().map {
                "\(lrvPrefix)_\(n.date)_\(n.time)_\($0)_\(n.sequence).\(ext("lrv"))"
            }
        case .calibration:
            let base = "\(n.prefix)_\(n.date)_\(n.time)_\(n.lensField)_\(n.sequence).\(n.fileExtension)"
            return ["MISC/\(base).pb", "../MISC/\(base).pb", "\(base).pb"]
        case .partnerLens:
            let partner: String
            switch n.lensField {
            case "00": partner = "10"
            case "10": partner = "00"
            default: return []
            }
            return ["\(n.prefix)_\(n.date)_\(n.time)_\(partner)_\(n.sequence).\(n.fileExtension)"]
        }
    }
}

extension Array where Element: Hashable {
    func uniqued() -> [Element] {
        var seen = Set<Element>()
        return filter { seen.insert($0).inserted }
    }
}
