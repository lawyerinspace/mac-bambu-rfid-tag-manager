import Foundation
import CryptoKit

/// Derives the MIFARE Classic sector keys for a Bambu Lab filament tag from its
/// UID. Bambu tags use per-tag keys computed with HKDF-SHA256, so the printer
/// (and this app) can authenticate without cracking. This is the fast path for
/// reading a genuine tag: derive → authenticate → dump, no key recovery.
///
/// Matches the reference deriveKeys.py (Bambu-Research-Group/RFID-Tag-Guide):
///     HKDF(uid, 6, master, SHA256, 16, context=b"RFID-A\0")
/// i.e. the UID is the HKDF input key material and the master key is the salt.
/// KeyA uses context "RFID-A", KeyB uses "RFID-B". Verified to reproduce the
/// community library's key files byte-for-byte.
enum BambuKeys {

    /// The published Bambu master key (HKDF salt).
    private static let master: [UInt8] = [
        0x9a, 0x75, 0x9c, 0xf2, 0xc4, 0xf7, 0xca, 0xff,
        0x22, 0x2c, 0xb9, 0x76, 0x9b, 0x41, 0xbc, 0x96,
    ]

    /// 96 bytes of key material (16 × 6-byte keys) for one context, or nil if the
    /// UID isn't 4 bytes.
    private static func derive(uidBytes: [UInt8], context: String) -> Data? {
        guard uidBytes.count == 4 else { return nil }
        let info = Data(Array(context.utf8) + [0x00])   // e.g. "RFID-A\0"
        let okm = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: SymmetricKey(data: Data(uidBytes)),
            salt: Data(master),
            info: info,
            outputByteCount: 6 * 16
        )
        return okm.withUnsafeBytes { Data($0) }
    }

    /// A 192-byte proxmark3 key file for `hf mf dump -k`: sixteen KeyA ("RFID-A")
    /// values followed by sixteen KeyB ("RFID-B") values — identical to the key
    /// files in the community library.
    static func keyFile(uid: String) -> Data? {
        let uidBytes = hexToBytes(uid)
        guard let keyA = derive(uidBytes: uidBytes, context: "RFID-A"),
              let keyB = derive(uidBytes: uidBytes, context: "RFID-B") else { return nil }
        return keyA + keyB
    }

    private static func hexToBytes(_ s: String) -> [UInt8] {
        let clean = s.filter(\.isHexDigit)
        var out: [UInt8] = []
        var i = clean.startIndex
        while i < clean.endIndex, let j = clean.index(i, offsetBy: 2, limitedBy: clean.endIndex) {
            if let v = UInt8(clean[i..<j], radix: 16) { out.append(v) }
            i = j
        }
        return out
    }
}
