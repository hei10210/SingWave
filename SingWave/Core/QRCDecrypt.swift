import Foundation

/// 1:1 port of Folia's `packages/folium-source-kit/src/qrcDecrypt.ts` DES schedule
/// plus zlib inflate. Folia's bit layout differs from CommonCrypto's standard 3DES
/// packing, so the exact permutation math is kept here verbatim.
enum QRCDecrypt {
    private static let sbox: [[UInt32]] = [
        [14, 4, 13, 1, 2, 15, 11, 8, 3, 10, 6, 12, 5, 9, 0, 7, 0, 15, 7, 4, 14, 2, 13, 1, 10, 6, 12, 11, 9, 5, 3, 8, 4, 1, 14, 8, 13, 6, 2, 11, 15, 12, 9, 7, 3, 10, 5, 0, 15, 12, 8, 2, 4, 9, 1, 7, 5, 11, 3, 14, 10, 0, 6, 13],
        [15, 1, 8, 14, 6, 11, 3, 4, 9, 7, 2, 13, 12, 0, 5, 10, 3, 13, 4, 7, 15, 2, 8, 15, 12, 0, 1, 10, 6, 9, 11, 5, 0, 14, 7, 11, 10, 4, 13, 1, 5, 8, 12, 6, 9, 3, 2, 15, 13, 8, 10, 1, 3, 15, 4, 2, 11, 6, 7, 12, 0, 5, 14, 9],
        [10, 0, 9, 14, 6, 3, 15, 5, 1, 13, 12, 7, 11, 4, 2, 8, 13, 7, 0, 9, 3, 4, 6, 10, 2, 8, 5, 14, 12, 11, 15, 1, 13, 6, 4, 9, 8, 15, 3, 0, 11, 1, 2, 12, 5, 10, 14, 7, 1, 10, 13, 0, 6, 9, 8, 7, 4, 15, 14, 3, 11, 5, 2, 12],
        [7, 13, 14, 3, 0, 6, 9, 10, 1, 2, 8, 5, 11, 12, 4, 15, 13, 8, 11, 5, 6, 15, 0, 3, 4, 7, 2, 12, 1, 10, 14, 9, 10, 6, 9, 0, 12, 11, 7, 13, 15, 1, 3, 14, 5, 2, 8, 4, 3, 15, 0, 6, 10, 10, 13, 8, 9, 4, 5, 11, 12, 7, 2, 14],
        [2, 12, 4, 1, 7, 10, 11, 6, 8, 5, 3, 15, 13, 0, 14, 9, 14, 11, 2, 12, 4, 7, 13, 1, 5, 0, 15, 10, 3, 9, 8, 6, 4, 2, 1, 11, 10, 13, 7, 8, 15, 9, 12, 5, 6, 3, 0, 14, 11, 8, 12, 7, 1, 14, 2, 13, 6, 15, 0, 9, 10, 4, 5, 3],
        [12, 1, 10, 15, 9, 2, 6, 8, 0, 13, 3, 4, 14, 7, 5, 11, 10, 15, 4, 2, 7, 12, 9, 5, 6, 1, 13, 14, 0, 11, 3, 8, 9, 14, 15, 5, 2, 8, 12, 3, 7, 0, 4, 10, 1, 13, 11, 6, 4, 3, 2, 12, 9, 5, 15, 10, 11, 14, 1, 7, 6, 0, 8, 13],
        [4, 11, 2, 14, 15, 0, 8, 13, 3, 12, 9, 7, 5, 10, 6, 1, 13, 0, 11, 7, 4, 9, 1, 10, 14, 3, 5, 12, 2, 15, 8, 6, 1, 4, 11, 13, 12, 3, 7, 14, 10, 15, 6, 8, 0, 5, 9, 2, 6, 11, 13, 8, 1, 4, 10, 7, 9, 5, 0, 15, 14, 2, 3, 12],
        [13, 2, 8, 4, 6, 15, 11, 1, 10, 9, 3, 14, 5, 0, 12, 7, 1, 15, 13, 8, 10, 3, 7, 4, 12, 5, 6, 11, 0, 14, 9, 2, 7, 11, 4, 1, 9, 12, 14, 2, 0, 6, 10, 13, 15, 3, 5, 8, 2, 1, 14, 7, 4, 10, 8, 13, 15, 12, 9, 0, 3, 5, 6, 11],
    ]

    private static let keyPermC: [Int] = [56, 48, 40, 32, 24, 16, 8, 0, 57, 49, 41, 33, 25, 17, 9, 1, 58, 50, 42, 34, 26, 18, 10, 2, 59, 51, 43, 35]
    private static let keyPermD: [Int] = [62, 54, 46, 38, 30, 22, 14, 6, 61, 53, 45, 37, 29, 21, 13, 5, 60, 52, 44, 36, 28, 20, 12, 4, 27, 19, 11, 3]
    private static let keyCompression: [Int] = [
        13, 16, 10, 23, 0, 4, 2, 27, 14, 5, 20, 9, 22, 18, 11, 3, 25, 7, 15, 6, 26, 19, 12, 1,
        40, 51, 30, 36, 46, 54, 29, 39, 50, 44, 32, 47, 43, 48, 38, 55, 33, 52, 45, 41, 49, 35, 28, 31
    ]
    private static let keyRoundShift: [UInt32] = [1, 1, 2, 2, 2, 2, 2, 2, 1, 2, 2, 2, 2, 2, 2, 1]

    @inline(__always)
    private static func bitnum(_ a: [UInt8], _ b: Int, _ c: UInt32) -> UInt32 {
        let index = (b / 32) * 4 + 3 - (b % 32) / 8
        let shift = 7 - (b % 8)
        return (UInt32(a[index] >> UInt8(shift)) & 1) << Int(c & 31)
    }

    @inline(__always)
    private static func bitnumIntr(_ a: UInt32, _ b: UInt32, _ c: UInt32) -> UInt32 {
        let shift = (31 - Int(b)) & 31
        return ((a >> shift) & 1) << Int(c & 31)
    }

    @inline(__always)
    private static func bitnumIntl(_ a: UInt32, _ b: UInt32, _ c: UInt32) -> UInt32 {
        let lshift = Int(b & 31)
        let rshift = Int(c & 31)
        return ((a << lshift) & 0x80000000) >> rshift
    }

    @inline(__always)
    private static func sboxBit(_ a: Int) -> Int {
        return (a & 32) | ((a & 31) >> 1) | ((a & 1) << 4)
    }

    private static func initialPermutation(_ input: ArraySlice<UInt8>) -> (UInt32, UInt32) {
        let d = Array(input) + [UInt8](repeating: 0, count: max(0, 8 - input.count))
        let s0: UInt32 =
            bitnum(d, 57, 31) | bitnum(d, 49, 30) | bitnum(d, 41, 29) | bitnum(d, 33, 28) | bitnum(d, 25, 27) | bitnum(d, 17, 26) | bitnum(d, 9, 25) | bitnum(d, 1, 24) |
            bitnum(d, 59, 23) | bitnum(d, 51, 22) | bitnum(d, 43, 21) | bitnum(d, 35, 20) | bitnum(d, 27, 19) | bitnum(d, 19, 18) | bitnum(d, 11, 17) | bitnum(d, 3, 16) |
            bitnum(d, 61, 15) | bitnum(d, 53, 14) | bitnum(d, 45, 13) | bitnum(d, 37, 12) | bitnum(d, 29, 11) | bitnum(d, 21, 10) | bitnum(d, 13, 9) | bitnum(d, 5, 8) |
            bitnum(d, 63, 7) | bitnum(d, 55, 6) | bitnum(d, 47, 5) | bitnum(d, 39, 4) | bitnum(d, 31, 3) | bitnum(d, 23, 2) | bitnum(d, 15, 1) | bitnum(d, 7, 0)

        let s1: UInt32 =
            bitnum(d, 56, 31) | bitnum(d, 48, 30) | bitnum(d, 40, 29) | bitnum(d, 32, 28) | bitnum(d, 24, 27) | bitnum(d, 16, 26) | bitnum(d, 8, 25) | bitnum(d, 0, 24) |
            bitnum(d, 58, 23) | bitnum(d, 50, 22) | bitnum(d, 42, 21) | bitnum(d, 34, 20) | bitnum(d, 26, 19) | bitnum(d, 18, 18) | bitnum(d, 10, 17) | bitnum(d, 2, 16) |
            bitnum(d, 60, 15) | bitnum(d, 52, 14) | bitnum(d, 44, 13) | bitnum(d, 36, 12) | bitnum(d, 28, 11) | bitnum(d, 20, 10) | bitnum(d, 12, 9) | bitnum(d, 4, 8) |
            bitnum(d, 62, 7) | bitnum(d, 54, 6) | bitnum(d, 46, 5) | bitnum(d, 38, 4) | bitnum(d, 30, 3) | bitnum(d, 22, 2) | bitnum(d, 14, 1) | bitnum(d, 6, 0)
        return (s0, s1)
    }

    private static func inversePermutation(_ s0: UInt32, _ s1: UInt32) -> [UInt8] {
        var data = [UInt8](repeating: 0, count: 8)
        data[3] = UInt8(bitnumIntr(s1, 7, 7) | bitnumIntr(s0, 7, 6) | bitnumIntr(s1, 15, 5) | bitnumIntr(s0, 15, 4) | bitnumIntr(s1, 23, 3) | bitnumIntr(s0, 23, 2) | bitnumIntr(s1, 31, 1) | bitnumIntr(s0, 31, 0))
        data[2] = UInt8(bitnumIntr(s1, 6, 7) | bitnumIntr(s0, 6, 6) | bitnumIntr(s1, 14, 5) | bitnumIntr(s0, 14, 4) | bitnumIntr(s1, 22, 3) | bitnumIntr(s0, 22, 2) | bitnumIntr(s1, 30, 1) | bitnumIntr(s0, 30, 0))
        data[1] = UInt8(bitnumIntr(s1, 5, 7) | bitnumIntr(s0, 5, 6) | bitnumIntr(s1, 13, 5) | bitnumIntr(s0, 13, 4) | bitnumIntr(s1, 21, 3) | bitnumIntr(s0, 21, 2) | bitnumIntr(s1, 29, 1) | bitnumIntr(s0, 29, 0))
        data[0] = UInt8(bitnumIntr(s1, 4, 7) | bitnumIntr(s0, 4, 6) | bitnumIntr(s1, 12, 5) | bitnumIntr(s0, 12, 4) | bitnumIntr(s1, 20, 3) | bitnumIntr(s0, 20, 2) | bitnumIntr(s1, 28, 1) | bitnumIntr(s0, 28, 0))
        data[7] = UInt8(bitnumIntr(s1, 3, 7) | bitnumIntr(s0, 3, 6) | bitnumIntr(s1, 11, 5) | bitnumIntr(s0, 11, 4) | bitnumIntr(s1, 19, 3) | bitnumIntr(s0, 19, 2) | bitnumIntr(s1, 27, 1) | bitnumIntr(s0, 27, 0))
        data[6] = UInt8(bitnumIntr(s1, 2, 7) | bitnumIntr(s0, 2, 6) | bitnumIntr(s1, 10, 5) | bitnumIntr(s0, 10, 4) | bitnumIntr(s1, 18, 3) | bitnumIntr(s0, 18, 2) | bitnumIntr(s1, 26, 1) | bitnumIntr(s0, 26, 0))
        data[5] = UInt8(bitnumIntr(s1, 1, 7) | bitnumIntr(s0, 1, 6) | bitnumIntr(s1, 9, 5) | bitnumIntr(s0, 9, 4) | bitnumIntr(s1, 17, 3) | bitnumIntr(s0, 17, 2) | bitnumIntr(s1, 25, 1) | bitnumIntr(s0, 25, 0))
        data[4] = UInt8(bitnumIntr(s1, 0, 7) | bitnumIntr(s0, 0, 6) | bitnumIntr(s1, 8, 5) | bitnumIntr(s0, 8, 4) | bitnumIntr(s1, 16, 3) | bitnumIntr(s0, 16, 2) | bitnumIntr(s1, 24, 1) | bitnumIntr(s0, 24, 0))
        return data
    }

    private static func roundF(_ state: UInt32, _ key: [UInt8]) -> UInt32 {
        let t1: UInt32 =
            bitnumIntl(state, 31, 0) |
            ((state & 0xf0000000) >> 1) |
            bitnumIntl(state, 4, 5) |
            bitnumIntl(state, 3, 6) |
            ((state & 0x0f000000) >> 3) |
            bitnumIntl(state, 8, 11) |
            bitnumIntl(state, 7, 12) |
            ((state & 0x00f00000) >> 5) |
            bitnumIntl(state, 12, 17) |
            bitnumIntl(state, 11, 18) |
            ((state & 0x000f0000) >> 7) |
            bitnumIntl(state, 16, 23)

        let t2: UInt32 =
            bitnumIntl(state, 15, 0) |
            ((state & 0x0000f000) << 15) |
            bitnumIntl(state, 20, 5) |
            bitnumIntl(state, 19, 6) |
            ((state & 0x00000f00) << 13) |
            bitnumIntl(state, 24, 11) |
            bitnumIntl(state, 23, 12) |
            ((state & 0x000000f0) << 11) |
            bitnumIntl(state, 28, 17) |
            bitnumIntl(state, 27, 18) |
            ((state & 0x0000000f) << 9) |
            bitnumIntl(state, 0, 23)

        let xs: [Int] = [
            Int((t1 >> 24) & 0xff) ^ Int(key[0]),
            Int((t1 >> 16) & 0xff) ^ Int(key[1]),
            Int((t1 >> 8) & 0xff) ^ Int(key[2]),
            Int((t2 >> 24) & 0xff) ^ Int(key[3]),
            Int((t2 >> 16) & 0xff) ^ Int(key[4]),
            Int((t2 >> 8) & 0xff) ^ Int(key[5])
        ]

        let out: UInt32 =
            (sbox[0][sboxBit(xs[0] >> 2)] << 28) |
            (sbox[1][sboxBit(((xs[0] & 3) << 4) | (xs[1] >> 4))] << 24) |
            (sbox[2][sboxBit(((xs[1] & 15) << 2) | (xs[2] >> 6))] << 20) |
            (sbox[3][sboxBit(xs[2] & 0x3f)] << 16) |
            (sbox[4][sboxBit(xs[3] >> 2)] << 12) |
            (sbox[5][sboxBit(((xs[3] & 3) << 4) | (xs[4] >> 4))] << 8) |
            (sbox[6][sboxBit(((xs[4] & 15) << 2) | (xs[5] >> 6))] << 4) |
            sbox[7][sboxBit(xs[5] & 0x3f)]

        let perm: [UInt32] = [15, 6, 19, 20, 28, 11, 27, 16, 0, 14, 22, 25, 4, 17, 30, 9, 1, 7, 23, 13, 31, 26, 2, 8, 18, 12, 29, 5, 21, 10, 3, 24]
        var result: UInt32 = 0
        for i in 0..<32 {
            result |= bitnumIntl(out, perm[i], UInt32(i))
        }
        return result
    }

    private static func cryptBlock(_ block: [UInt8], _ key: [[UInt8]]) -> [UInt8] {
        var (s0, s1) = initialPermutation(ArraySlice(block))
        for idx in 0..<15 {
            let previousS1 = s1
            s1 = roundF(s1, key[idx]) ^ s0
            s0 = previousS1
        }
        s0 = roundF(s1, key[15]) ^ s0
        return inversePermutation(s0, s1)
    }

    private static func keySchedule(_ key: [UInt8], _ mode: Int) -> [[UInt8]] {
        var schedule = [[UInt8]](repeating: [UInt8](repeating: 0, count: 6), count: 16)
        var c: UInt32 = 0
        var d: UInt32 = 0
        for i in 0..<28 {
            c |= bitnum(key, keyPermC[i], UInt32(31 - i))
            d |= bitnum(key, keyPermD[i], UInt32(31 - i))
        }
        for i in 0..<16 {
            let shift = keyRoundShift[i]
            c = ((c << shift) | (c >> (28 - shift))) & 0xfffffff0
            d = ((d << shift) | (d >> (28 - shift))) & 0xfffffff0
            let togen = mode == 0 ? 15 - i : i
            for j in 0..<6 { schedule[togen][j] = 0 }
            for j in 0..<24 {
                schedule[togen][j / 8] |= UInt8(bitnumIntr(c, UInt32(keyCompression[j]), UInt32(7 - (j % 8))))
            }
            for j in 24..<48 {
                schedule[togen][j / 8] |= UInt8(bitnumIntr(d, UInt32(keyCompression[j] - 27), UInt32(7 - (j % 8))))
            }
        }
        return schedule
    }

    static func decryptData(_ encrypted: [UInt8]) -> String? {
        guard !encrypted.isEmpty else { return nil }
        let keyBytes = Array("!@#)(*$%123ZXC!@!@#)(NHL".utf8)
        let schedules = [
            keySchedule(Array(keyBytes[16..<24]), 0),
            keySchedule(Array(keyBytes[8..<16]), 1),
            keySchedule(Array(keyBytes[0..<8]), 0)
        ]

        var decrypted = [UInt8]()
        decrypted.reserveCapacity(encrypted.count)
        var offset = 0
        while offset < encrypted.count {
            let end = min(encrypted.count, offset + 8)
            let chunk = Array(encrypted[offset..<end])
            var block = chunk + [UInt8](repeating: 0, count: 8 - chunk.count)
            for schedule in schedules {
                block = cryptBlock(block, schedule)
            }
            decrypted.append(contentsOf: block[0..<chunk.count])
            offset += 8
        }

        var outLen: Int = 0
        guard let rawPtr = decrypted.withUnsafeBufferPointer({ ptr in
            sw_zlib_inflate(ptr.baseAddress, ptr.count, &outLen)
        }) else {
            return nil
        }
        defer { sw_free_buffer(rawPtr) }
        let data = Data(bytes: rawPtr, count: outLen)
        return String(data: data, encoding: .utf8)
    }

    static func decryptHex(_ hex: String) -> String? {
        let trimmed = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count % 2 == 0 else { return nil }
        var bytes = [UInt8]()
        bytes.reserveCapacity(trimmed.count / 2)
        var idx = trimmed.startIndex
        while idx < trimmed.endIndex {
            let next = trimmed.index(idx, offsetBy: 2)
            guard let byte = UInt8(trimmed[idx..<next], radix: 16) else { return nil }
            bytes.append(byte)
            idx = next
        }
        return decryptData(bytes)
    }
}
