import CommonCrypto
import Foundation

// 带密码的 zip 用到的校验和解密：CRC-32、传统 ZipCrypto、WinZip AES。
// 只解密，不加密；测试里另写加密函数做往返。

/// zip 用的 CRC-32（多项式 0xEDB88320）。
///
/// 既用来校验解出来的内容，也是传统 ZipCrypto 更新密钥的一步。
nonisolated enum BillImportCRC32 {
    /// 按字节查表用的 256 项表。
    static let table: [UInt32] = (0..<256).map { (index: Int) -> UInt32 in
        var value = UInt32(index)
        for _ in 0..<8 {
            value = (value & 1) != 0 ? (0xEDB8_8320 ^ (value >> 1)) : (value >> 1)
        }
        return value
    }

    /// 算一段字节的 CRC-32。
    ///
    /// - Parameter bytes: 要算的字节。
    /// - Returns: 和 zip 目录里记的同一种 CRC-32。
    static func checksum(_ bytes: [UInt8]) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        table.withUnsafeBufferPointer { lookup in
            for byte in bytes {
                crc = lookup[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
            }
        }
        return crc ^ 0xFFFF_FFFF
    }
}

/// 传统 ZipCrypto 的三个密钥，按 PKWARE APPNOTE 6.1 更新。
nonisolated struct BillImportZipCryptoState {
    private var key0: UInt32 = 0x1234_5678
    private var key1: UInt32 = 0x2345_6789
    private var key2: UInt32 = 0x3456_7890
    /// CRC-32 查表，取一次放在这里，逐字节更新时不用反复取静态属性。
    private let table = BillImportCRC32.table

    /// 用密码初始化三个密钥。
    ///
    /// - Parameter password: 密码的字节（UTF-8）。
    init(password: [UInt8]) {
        for byte in password {
            update(with: byte)
        }
    }

    /// 用一个明文字节更新密钥。
    mutating func update(with byte: UInt8) {
        key0 = crc(key0, byte)
        key1 = (key1 &+ (key0 & 0xFF)) &* 134_775_813 &+ 1
        key2 = crc(key2, UInt8(truncatingIfNeeded: key1 >> 24))
    }

    /// 当前位置的密钥流字节，和密文或明文异或。
    var streamByte: UInt8 {
        let temp = (key2 | 2) & 0xFFFF
        return UInt8(truncatingIfNeeded: (temp &* (temp ^ 1)) >> 8)
    }

    /// 解密一个字节，同时用解出的明文更新密钥。
    mutating func decrypt(_ byte: UInt8) -> UInt8 {
        let plain = byte ^ streamByte
        update(with: plain)
        return plain
    }

    /// CRC-32 的单字节更新。
    private func crc(_ value: UInt32, _ byte: UInt8) -> UInt32 {
        table[Int((value ^ UInt32(byte)) & 0xFF)] ^ (value >> 8)
    }
}

/// 压缩包条目的解密。
nonisolated enum BillImportZipCrypto {
    /// 解密传统 ZipCrypto 加密的条目数据（含开头 12 字节的加密头）。
    ///
    /// 加密头最后一个字节是校验字节：一般是 CRC 的最高字节，带数据描述符（通用标志位 bit 3）时是修改时间的高字节。
    /// 校验字节只有 1 字节，错密码也有小概率蒙对，调用方解出来后还要再核一次 CRC。
    ///
    /// - Parameters:
    ///   - data: 条目的原始数据（加密头 + 密文）。
    ///   - password: 密码的字节。
    ///   - checkBytes: 认可的校验字节；任一个对上就算密码可能对。
    /// - Returns: 解密后的数据（还没解压）。
    /// - Throws: 校验字节对不上时抛 `BillImportReadError.wrongPassword`，数据太短抛 `unreadable`。
    static func decryptTraditional(
        _ data: ArraySlice<UInt8>,
        password: [UInt8],
        checkBytes: [UInt8]
    ) throws -> [UInt8] {
        guard data.count >= 12 else { throw BillImportReadError.unreadable }
        var state = BillImportZipCryptoState(password: password)
        let start = data.startIndex
        var lastHeaderByte: UInt8 = 0
        for index in start..<(start + 12) {
            lastHeaderByte = state.decrypt(data[index])
        }
        guard checkBytes.contains(lastHeaderByte) else { throw BillImportReadError.wrongPassword }

        var output: [UInt8] = []
        output.reserveCapacity(data.count - 12)
        for index in (start + 12)..<data.endIndex {
            output.append(state.decrypt(data[index]))
        }
        return output
    }

    /// 解密 WinZip AES（AE-1 / AE-2）加密的条目数据。
    ///
    /// 数据布局：盐（8/12/16 字节）、2 字节密码校验值、密文、10 字节 HMAC-SHA1 认证码。
    /// 密钥用 PBKDF2-HMAC-SHA1 迭代 1000 次派生，前一段是 AES 密钥，中间一段是 HMAC 密钥，最后 2 字节是校验值。
    /// 密文是 CTR 模式，计数器小端、从 1 开始。
    ///
    /// - Parameters:
    ///   - data: 条目的原始数据。
    ///   - password: 密码的字节（UTF-8）。
    ///   - strength: 额外字段里的强度：1 = AES-128，2 = AES-192，3 = AES-256。
    /// - Returns: 解密后的数据（还没解压）。
    /// - Throws: 校验值或认证码对不上抛 `wrongPassword`，格式不对抛 `unreadable`。
    static func decryptWinZipAES(
        _ data: ArraySlice<UInt8>,
        password: [UInt8],
        strength: UInt8
    ) throws -> [UInt8] {
        guard let keyLength = aesKeyLength(strength: strength) else { throw BillImportReadError.unreadable }
        let saltLength = keyLength / 2
        guard data.count >= saltLength + 2 + 10 else { throw BillImportReadError.unreadable }

        let start = data.startIndex
        let salt = Array(data[start..<(start + saltLength)])
        let verifier = Array(data[(start + saltLength)..<(start + saltLength + 2)])
        let body = Array(data[(start + saltLength + 2)..<(data.endIndex - 10)])
        let authCode = Array(data[(data.endIndex - 10)..<data.endIndex])

        let keys = try winZipAESKeys(password: password, salt: salt, keyLength: keyLength)
        guard keys.verifier == verifier else { throw BillImportReadError.wrongPassword }
        let mac = hmacSHA1(key: keys.macKey, data: body)
        guard Array(mac.prefix(10)) == authCode else { throw BillImportReadError.wrongPassword }
        return try aesCTR(body, key: keys.encryptionKey)
    }

    /// WinZip AES 强度对应的密钥字节数；不认识的强度为 nil。
    static func aesKeyLength(strength: UInt8) -> Int? {
        switch strength {
        case 1: 16
        case 2: 24
        case 3: 32
        default: nil
        }
    }

    /// 从密码和盐派生 WinZip AES 的三样东西：AES 密钥、HMAC 密钥、2 字节密码校验值。
    ///
    /// - Parameters:
    ///   - password: 密码的字节。
    ///   - salt: 条目开头的盐。
    ///   - keyLength: AES 密钥字节数（16/24/32）。
    /// - Throws: CommonCrypto 失败时抛 `unreadable`。
    static func winZipAESKeys(
        password: [UInt8],
        salt: [UInt8],
        keyLength: Int
    ) throws -> (encryptionKey: [UInt8], macKey: [UInt8], verifier: [UInt8]) {
        let derived = try pbkdf2SHA1(password: password, salt: salt, rounds: 1000, length: keyLength * 2 + 2)
        return (
            Array(derived[0..<keyLength]),
            Array(derived[keyLength..<(keyLength * 2)]),
            Array(derived[(keyLength * 2)..<(keyLength * 2 + 2)])
        )
    }

    /// PBKDF2-HMAC-SHA1。
    ///
    /// - Parameters:
    ///   - password: 密码的字节，不能为空。
    ///   - salt: 盐。
    ///   - rounds: 迭代次数。
    ///   - length: 要派生的字节数。
    /// - Throws: CommonCrypto 失败时抛 `unreadable`。
    static func pbkdf2SHA1(password: [UInt8], salt: [UInt8], rounds: UInt32, length: Int) throws -> [UInt8] {
        guard !password.isEmpty, length > 0 else { throw BillImportReadError.unreadable }
        var derived = [UInt8](repeating: 0, count: length)
        let status: Int32 = password.withUnsafeBytes { passwordBytes in
            salt.withUnsafeBufferPointer { saltBuffer in
                derived.withUnsafeMutableBufferPointer { derivedBuffer in
                    CCKeyDerivationPBKDF(
                        CCPBKDFAlgorithm(kCCPBKDF2),
                        passwordBytes.baseAddress?.assumingMemoryBound(to: CChar.self),
                        password.count,
                        saltBuffer.baseAddress,
                        salt.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA1),
                        rounds,
                        derivedBuffer.baseAddress,
                        length
                    )
                }
            }
        }
        guard status == Int32(kCCSuccess) else { throw BillImportReadError.unreadable }
        return derived
    }

    /// HMAC-SHA1，返回完整 20 字节。
    static func hmacSHA1(key: [UInt8], data: [UInt8]) -> [UInt8] {
        var mac = [UInt8](repeating: 0, count: Int(CC_SHA1_DIGEST_LENGTH))
        key.withUnsafeBytes { keyBytes in
            data.withUnsafeBytes { dataBytes in
                mac.withUnsafeMutableBytes { macBytes in
                    CCHmac(
                        CCHmacAlgorithm(kCCHmacAlgSHA1),
                        keyBytes.baseAddress,
                        key.count,
                        dataBytes.baseAddress,
                        data.count,
                        macBytes.baseAddress
                    )
                }
            }
        }
        return mac
    }

    /// 用 AES-ECB 加密若干个 16 字节块（不填充）；CTR 的密钥流就是加密后的计数器块。
    ///
    /// - Parameters:
    ///   - blocks: 长度是 16 的倍数的明文。
    ///   - key: 16/24/32 字节的 AES 密钥。
    /// - Throws: 长度不对或 CommonCrypto 失败时抛 `unreadable`。
    static func aesECBEncrypt(_ blocks: [UInt8], key: [UInt8]) throws -> [UInt8] {
        guard !blocks.isEmpty, blocks.count % kCCBlockSizeAES128 == 0 else { throw BillImportReadError.unreadable }
        var output = [UInt8](repeating: 0, count: blocks.count)
        var moved = 0
        let status: CCCryptorStatus = blocks.withUnsafeBytes { input in
            key.withUnsafeBytes { keyBytes in
                output.withUnsafeMutableBytes { out in
                    CCCrypt(
                        CCOperation(kCCEncrypt),
                        CCAlgorithm(kCCAlgorithmAES),
                        CCOptions(kCCOptionECBMode),
                        keyBytes.baseAddress,
                        key.count,
                        nil,
                        input.baseAddress,
                        blocks.count,
                        out.baseAddress,
                        out.count,
                        &moved
                    )
                }
            }
        }
        guard status == CCCryptorStatus(kCCSuccess), moved == blocks.count else {
            throw BillImportReadError.unreadable
        }
        return output
    }

    /// WinZip 的 AES-CTR：计数器是小端整数、从 1 开始，每块加 1；加密解密是同一个运算。
    ///
    /// CommonCrypto 自带的 CTR 是大端计数器，对不上，所以自己拼计数器块、成批用 ECB 加密得到密钥流。
    ///
    /// - Parameters:
    ///   - input: 密文（或明文）。
    ///   - key: AES 密钥。
    /// - Throws: CommonCrypto 失败时抛 `unreadable`。
    static func aesCTR(_ input: [UInt8], key: [UInt8]) throws -> [UInt8] {
        guard !input.isEmpty else { return [] }
        let blockSize = kCCBlockSizeAES128
        let blocksPerBatch = 4096
        var output = [UInt8](repeating: 0, count: input.count)
        var counter: UInt64 = 1
        var offset = 0
        while offset < input.count {
            let remaining = input.count - offset
            let blockCount = min(blocksPerBatch, (remaining + blockSize - 1) / blockSize)
            var counterBlocks = [UInt8](repeating: 0, count: blockCount * blockSize)
            for block in 0..<blockCount {
                // 16 字节小端计数器：文件不会超过 2^64 块，高 8 字节一直是 0
                var value = counter
                for byteIndex in 0..<8 {
                    counterBlocks[block * blockSize + byteIndex] = UInt8(truncatingIfNeeded: value)
                    value >>= 8
                }
                counter &+= 1
            }
            let keystream = try aesECBEncrypt(counterBlocks, key: key)
            let length = min(remaining, blockCount * blockSize)
            for index in 0..<length {
                output[offset + index] = input[offset + index] ^ keystream[index]
            }
            offset += length
        }
        return output
    }
}
