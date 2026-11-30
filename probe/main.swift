import Foundation

let displays = DDCDisplay.all()
print("displays:", displays.count)
for d in displays {
    print(d.location)
    do { print("CAPS:", try d.capabilities()) } catch { print("caps error:", error) }
    for code: UInt8 in [0x10, 0x12, 0x60, 0x62, 0x14, 0xDC, 0xD6, 0xC0, 0xC6, 0xC8, 0xC9, 0xDF, 0xE0, 0xE1, 0xE2, 0xE7, 0xE8, 0xE9, 0xEA, 0xEE, 0xF0, 0xFA, 0xFD] {
        do { let v = try d.read(code); print(String(format: "0x%02X = %d / %d", code, v.current, v.max)) }
        catch { print(String(format: "0x%02X err %@", code, "\(error)")) }
    }
}
