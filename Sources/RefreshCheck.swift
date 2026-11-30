import AppKit
import CoreVideo
import Foundation

/// One saved refresh-rate check, so two cables can be compared side by side.
struct RefreshCheckRecord: Codable, Identifiable, Equatable {
    var id = UUID()
    var at: Date
    var label: String          // what the user called this cable, e.g. "8K cable"
    var port: String           // HDMI 1, DisplayPort 1, Thunderbolt…
    var resolution: String
    var macHz: Double          // what macOS says it is sending
    var measuredHz: Double     // frames actually delivered, counted
    var monitorHz: Double      // what the monitor says it receives (VCP 0xAE), 0 = unknown
    var monitorKHz: Double     // line rate from the monitor (VCP 0xAC), 0 = unknown
    var bestHzHere: Double     // highest rate offered at this resolution
    var bestHzAny: Double      // highest rate offered at any resolution
    var bestHzAnyMode: String  // the resolution that offers it
    var displayKey: String = "" // vendor/model of the screen, so saved checks never mix monitors
}

/// Plain-words outcome of a check.
enum RefreshVerdict {
    case active            // asked for high rate and every side agrees
    case notSelected       // the link can do better, macOS is set lower
    case linkLimited       // the link itself cannot offer more
    case disagreement      // the sides do not agree, so something is dropping frames
    case macSideOnly       // the Mac's two views agree, but the monitor would not confirm
    case unverified        // nothing independent answered, so nothing is proven
    case noDisplay

    var ok: Bool { self == .active || self == .macSideOnly }

    /// True only when something outside the macOS mode setting confirmed the rate.
    var proven: Bool { self == .active }
}

struct RefreshReport {
    var record: RefreshCheckRecord
    var verdict: RefreshVerdict
    var headline: String
    var detail: String
    var ratesOffered: [Double]
    var monitorAnswered: Bool
    var bandwidthNote: String
}

enum RefreshCheck {
    /// How many non-built-in screens are attached. With more than one we cannot be sure
    /// the macOS mode and the DDC reading describe the same panel.
    static func externalCount() -> Int {
        NSScreen.screens.filter { s in
            let id = (s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
            return id != 0 && CGDisplayIsBuiltin(id) == 0
        }.count
    }

    /// The Dell (or any non-built-in screen), never the built-in panel.
    static func externalDisplay() -> (id: CGDirectDisplayID, screen: NSScreen)? {
        for s in NSScreen.screens {
            let id = (s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
            if id != 0 && CGDisplayIsBuiltin(id) == 0 { return (id, s) }
        }
        return nil
    }

    /// Counts real frame ticks for `seconds` so we measure the link, not what macOS claims.
    /// The display link fires on the screen's own vertical sync whether or not anything is drawn.
    static func measureHz(_ id: CGDirectDisplayID, seconds: Double = 1.5, done: @escaping (Double) -> Void) {
        var link: CVDisplayLink?
        guard CVDisplayLinkCreateWithCGDisplay(id, &link) == kCVReturnSuccess, let link else { done(0); return }
        final class Box { var first: UInt64 = 0; var last: UInt64 = 0; var count = 0 }
        let box = Box()
        let holder = Unmanaged.passRetained(box).toOpaque()
        CVDisplayLinkSetOutputCallback(link, { _, now, _, _, _, ctx in
            let b = Unmanaged<Box>.fromOpaque(ctx!).takeUnretainedValue()
            let t = now.pointee.hostTime
            if b.first == 0 { b.first = t } else { b.last = t; b.count += 1 }
            return kCVReturnSuccess
        }, holder)
        CVDisplayLinkStart(link)
        DispatchQueue.global().asyncAfter(deadline: .now() + seconds) {
            CVDisplayLinkStop(link)
            var info = mach_timebase_info_data_t()
            mach_timebase_info(&info)
            let span = Double(box.last &- box.first) * Double(info.numer) / Double(info.denom) / 1e9
            let hz = (box.count > 1 && span > 0.2) ? Double(box.count) / span : 0
            // Stop does not promise an in-flight tick has returned, so let the box outlive it.
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) {
                Unmanaged<Box>.fromOpaque(holder).release()
            }
            DispatchQueue.main.async { done(hz) }
        }
    }

    /// Everything except the measured rate, which arrives later from `measureHz`.
    static func gather(port: String, monitorHz: Double, monitorKHz: Double, label: String) -> RefreshReport {
        guard let (id, _) = externalDisplay(), let mode = CGDisplayCopyDisplayMode(id) else {
            return RefreshReport(
                record: RefreshCheckRecord(at: Date(), label: label, port: port, resolution: "—",
                                           macHz: 0, measuredHz: 0, monitorHz: 0, monitorKHz: 0,
                                           bestHzHere: 0, bestHzAny: 0, bestHzAnyMode: "—", displayKey: ""),
                verdict: .noDisplay, headline: "No external screen found",
                detail: "Plug the monitor in, then run the check again.",
                ratesOffered: [], monitorAnswered: false, bandwidthNote: "")
        }
        // Ask for every mode, scaled duplicates included, or the mode in use may be missing
        // from the list and a faster one would look like it does not exist.
        let opts = [kCGDisplayShowDuplicateLowResolutionModes as String: true] as CFDictionary
        let modes = (CGDisplayCopyAllDisplayModes(id, opts) as? [CGDisplayMode])
            ?? (CGDisplayCopyAllDisplayModes(id, nil) as? [CGDisplayMode]) ?? []
        // Only modes the Displays pane would really offer, or we could tell the user to
        // pick a rate that is not in the menu.
        let usable = modes.filter { $0.isUsableForDesktopGUI() }
        let pool = usable.isEmpty ? modes : usable
        let samePixels = pool.filter { $0.pixelWidth == mode.pixelWidth && $0.pixelHeight == mode.pixelHeight }
        let samePoints = pool.filter { $0.width == mode.width && $0.height == mode.height }
        // Fall back outward rather than to the current rate, which would read as a pass.
        let bestHere = samePixels.map(\.refreshRate).max()
            ?? samePoints.map(\.refreshRate).max()
            ?? pool.map(\.refreshRate).max()
            ?? mode.refreshRate
        // Only count genuinely smaller pictures, so we never suggest a "lower resolution"
        // that is really a bigger one.
        let smaller = pool.filter { $0.pixelWidth * $0.pixelHeight < mode.pixelWidth * mode.pixelHeight }
        let bestAny = max(smaller.map(\.refreshRate).max() ?? 0, bestHere)
        let bestMode = smaller.filter { $0.refreshRate == bestAny }
            .max { $0.pixelWidth * $0.pixelHeight < $1.pixelWidth * $1.pixelHeight }
        let rates = Array(Set(pool.map(\.refreshRate))).sorted()
        let rec = RefreshCheckRecord(
            at: Date(), label: label, port: port,
            resolution: "\(mode.pixelWidth) × \(mode.pixelHeight)",
            macHz: mode.refreshRate, measuredHz: 0,
            monitorHz: monitorHz, monitorKHz: monitorKHz,
            bestHzHere: bestHere, bestHzAny: bestAny,
            bestHzAnyMode: bestMode.map { "\($0.pixelWidth) × \($0.pixelHeight)" } ?? "—",
            displayKey: displayKey(id))
        // Rough size of the signal, for context only. It assumes 10-bit colour and about
        // 10% blanking, and the Mac may be compressing the picture, which this cannot see.
        let gbps = Double(mode.pixelWidth * mode.pixelHeight) * mode.refreshRate * 30 * 1.1 / 1e9
        var note = String(format: "Rough size of this picture: about %.0f Gb/s before any compression.", gbps)
        if port.contains("HDMI") {
            note += gbps > 14.4 ? " That is more than HDMI 2.0 speed, so this link is running at HDMI 2.1 speed or compressing the picture. The cable in now is carrying it either way."
                                : " HDMI 2.0 speed is enough for this."
        }
        return RefreshReport(record: rec, verdict: .active, headline: "", detail: "",
                             ratesOffered: rates, monitorAnswered: monitorHz > 0, bandwidthNote: note)
    }

    /// Fills in the measured rate and works out the verdict in plain words.
    static func judge(_ r: RefreshReport, measured: Double) -> RefreshReport {
        var out = r
        out.record.measuredHz = measured
        if r.verdict == .noDisplay { return out }
        let rec = out.record
        let mac = rec.macHz
        let close = { (a: Double, b: Double) in b > 0 && abs(a - b) <= max(2.0, a * 0.03) }
        let measuredOK = measured > 0
        let monitorAgrees = !r.monitorAnswered || close(mac, rec.monitorHz)
        let measuredAgrees = !measuredOK || close(mac, measured)

        if !monitorAgrees || !measuredAgrees {
            // With two external screens the mode and the DDC reading may be different
            // panels, so a mismatch proves nothing.
            if externalCount() > 1 && !monitorAgrees && measuredAgrees {
                out.verdict = .macSideOnly
                out.headline = String(format: "%.0f Hz on the Mac side.", mac)
                out.detail = String(format: "macOS is sending %.0f Hz over %@, but more than one external screen is attached, so the %.2f Hz the monitor reported may belong to the other one. Unplug the other screen and check again.", mac, rec.port, rec.monitorHz)
                return out
            }
            out.verdict = .disagreement
            out.headline = String(format: "The sides do not agree. macOS says %.0f Hz.", mac)
            var why: [String] = []
            if !measuredAgrees { why.append(String(format: "the Mac's own frame clock is running at about %.1f Hz", measured)) }
            if !monitorAgrees { why.append(String(format: "the monitor says it is receiving %.2f Hz", rec.monitorHz)) }
            out.detail = "Here " + why.joined(separator: ", and ")
                + ". Something between the Mac and the panel is not keeping up. " + cableAdvice(rec.port)
            return out
        }
        // macOS is set below what this link offers.
        if rec.bestHzHere > mac + 0.5 {
            out.verdict = .notSelected
            out.headline = String(format: "The link can do %.0f Hz, but macOS is set to %.0f Hz.", rec.bestHzHere, mac)
            out.detail = String(format: "The cable and port are fine. Open System Settings, Displays, and pick %.0f Hz for this screen.", rec.bestHzHere.rounded())
            return out
        }
        // macOS is at the top of what this link offers. That is only good news if the top is high.
        let bar = highBar(resolution: rec.resolution, displayKey: rec.displayKey)
        if mac >= bar - 0.5 {
            var parts = [String(format: "macOS is sending %.0f Hz over %@", mac, rec.port)]
            if measuredOK { parts.append(String(format: "the Mac's frame clock is running at %.1f Hz", measured)) }
            if r.monitorAnswered {
                // Only this reading comes from outside the Mac, so only it can prove the rate.
                parts.append(String(format: "and the monitor itself reports %.2f Hz coming in", rec.monitorHz))
                out.verdict = .active
                out.headline = String(format: "%.0f Hz is live.", mac)
                out.detail = parts.joined(separator: ", ") + ". This is the highest rate this link offers at \(rec.resolution)."
                if !measuredOK { out.detail += " The frame count did not run this time, but the monitor's own answer is the proof that matters." }
            } else if measuredOK {
                out.verdict = .macSideOnly
                out.headline = String(format: "%.0f Hz on the Mac side.", mac)
                out.detail = parts.joined(separator: ", ")
                    + ". The monitor did not answer when asked what it is receiving, so nothing outside the Mac has confirmed this. Run the check again, and if the monitor stays silent, wake it and try once more."
            } else {
                out.verdict = .unverified
                out.headline = "Could not verify the rate."
                out.detail = String(format: "macOS says it is sending %.0f Hz over %@, but the monitor did not answer and the frame count did not run, so nothing confirms it. Run the check again.", mac, rec.port)
            }
            return out
        }
        out.verdict = .linkLimited
        out.headline = String(format: "This link tops out at %.0f Hz.", rec.bestHzHere)
        var why = String(format: "At %@ the most on offer is %.0f Hz.", rec.resolution, rec.bestHzHere)
        if rec.bestHzAny > rec.bestHzHere + 0.5 {
            why += String(format: " A smaller picture (%@) does offer %.0f Hz.", rec.bestHzAnyMode, rec.bestHzAny)
        }
        if let better = bestSaved(resolution: rec.resolution, displayKey: rec.displayKey),
           better.bestHzHere > rec.bestHzHere + 0.5 {
            why += String(format: " An earlier check (%@) reached %.0f Hz here, so that setup was faster than this one.",
                           better.label.isEmpty ? "unnamed" : better.label, better.bestHzHere)
        }
        why += " " + cableAdvice(rec.port)
        out.detail = why
        return out
    }

    /// What to try next, in words that fit the port actually in use.
    static func cableAdvice(_ port: String) -> String {
        if port.contains("HDMI") {
            return "Try the other HDMI cable, keep it short, and check whether this input has an HDMI 2.1 switch in the monitor's own menu."
        }
        if port.contains("Thunderbolt") || port.contains("USB-C") {
            return "Try a Thunderbolt 4 or USB4 (40 Gb/s) cable, and keep it short."
        }
        if port.contains("DisplayPort") {
            return "Try a certified DisplayPort 1.4 or 2.1 cable, and keep it short."
        }
        return "Try the other cable for this port, and keep it short."
    }

    /// Which screen a saved check belongs to, so two monitors never get compared.
    static func displayKey(_ id: CGDirectDisplayID) -> String {
        String(format: "%04X:%04X", CGDisplayVendorNumber(id), CGDisplayModelNumber(id))
    }

    /// The rate a pass has to reach: the best any saved check ever reached at this size,
    /// or 100 Hz when nothing is saved. Without this a 60 Hz-only cable would read as a pass.
    static func highBar(resolution: String, displayKey: String) -> Double {
        max(100, bestSaved(resolution: resolution, displayKey: displayKey)?.bestHzHere ?? 0)
    }

    /// The best saved check on the SAME screen at the same picture size.
    static func bestSaved(resolution: String, displayKey: String) -> RefreshCheckRecord? {
        history()
            .filter { $0.resolution == resolution && $0.displayKey == displayKey && !$0.displayKey.isEmpty }
            .max { $0.bestHzHere < $1.bestHzHere }
    }

    /// Reads the three codes that say what the monitor is receiving, straight from the
    /// monitor. Shared by the tab and the command line so both see the same fresh values.
    /// Call off the main thread: each read takes about 150 ms.
    static func readSignal(_ display: DDCDisplay?) -> (port: String, hz: Double, khz: Double) {
        guard let d = display ?? DDCDisplay.all().first else { return ("unknown port", 0, 0) }
        var port = "unknown port"
        var hz = 0.0
        var khz = 0.0
        if let r = try? d.read(0x60) { port = VCPCatalog.label(0x60, value: r.current) }
        if let r = try? d.read(0xAE) { hz = Double(r.current) / 100 }
        if let r = try? d.read(0xAC) { khz = Double(r.max << 16 | r.current) / 1000 }
        return (port, hz, khz)
    }

    // MARK: - Saved checks

    private static let key = "refreshChecks"

    static func history() -> [RefreshCheckRecord] {
        guard let d = UserDefaults.standard.data(forKey: key),
              let v = try? JSONDecoder().decode([RefreshCheckRecord].self, from: d) else { return [] }
        return v
    }

    /// Saves a check. Records with nothing in them are dropped, so they cannot push a
    /// real named result out of the list.
    static func save(_ rec: RefreshCheckRecord) -> [RefreshCheckRecord] {
        guard rec.bestHzHere > 0, rec.macHz > 0 else { return history() }
        var all = history()
        all.insert(rec, at: 0)
        if all.count > 12 { all.removeLast(all.count - 12) }
        if let d = try? JSONEncoder().encode(all) { UserDefaults.standard.set(d, forKey: key) }
        return all
    }

    static func clearHistory() {
        UserDefaults.standard.removeObject(forKey: key)
    }

    static func line(_ r: RefreshCheckRecord) -> String {
        String(format: "Refresh check [%@]: %@ · %@ · macOS %.0f Hz · measured %.1f Hz · monitor %@ · best offered here %.0f Hz",
               r.label.isEmpty ? "unnamed" : r.label, r.port, r.resolution, r.macHz, r.measuredHz,
               r.monitorHz > 0 ? String(format: "%.2f Hz", r.monitorHz) : "no answer", r.bestHzHere)
    }
}
