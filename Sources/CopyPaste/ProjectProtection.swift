import AppleArchive
import Foundation
import System

// Use the system password profile for the whole file, including its project
// name and labels. Only the encrypted bytes go to disk during a protected export.
enum ProjectProtection {
    static let passwordRequired = AppError("Enter the project password.")
    static let cannotUnlock = AppError("Could not unlock this file. Check the password and the file.")
    private static var profile: ArchiveEncryptionContext.Profile { .hkdf_sha256_aesctr_hmac__scrypt__none }

    static func write(_ data: Data, to url: URL, password: String) throws {
        let context = ArchiveEncryptionContext(profile: profile, compressionAlgorithm: .none)
        try setPassword(password, on: context)
        guard let output = ArchiveByteStream.fileStream(path: FilePath(url.path), mode: .writeOnly,
            options: [.create, .exclusiveCreate], permissions: [.ownerRead, .ownerWrite]),
              let stream = ArchiveByteStream.encryptionStream(writingTo: output, encryptionContext: context, threadCount: 1)
        else { throw AppError("Could not protect this project file.") }
        let written = try data.withUnsafeBytes { try stream.write(from: $0) }
        try stream.close()
        try output.close()
        guard written == data.count else { throw AppError("Could not finish saving the project file.") }
    }

    static func read(_ file: FileHandle, size: Int, password: String) throws -> Data {
        do {
            let fd = FileDescriptor(rawValue: file.fileDescriptor)
            guard let input = ArchiveByteStream.fileStream(fd: fd, automaticClose: false),
                  let context = ArchiveEncryptionContext(from: input), context.profile == profile else { throw cannotUnlock }
            defer { try? input.close() }
            try setPassword(password, on: context)
            guard let stream = ArchiveByteStream.decryptionStream(readingFrom: input, encryptionContext: context, threadCount: 1),
                  context.containerSize == size, context.compressionAlgorithm == .none,
                  context.rawSize > 0, context.rawSize <= Capture.maximumBytes else { throw cannotUnlock }
            var data = Data(count: context.rawSize + 1)
            let count = try data.withUnsafeMutableBytes { try stream.read(into: $0) }
            try stream.close()
            guard count == context.rawSize else { throw cannotUnlock }
            data.removeLast()
            return data
        } catch { throw cannotUnlock }
    }

    private static func setPassword(_ password: String, on context: ArchiveEncryptionContext) throws {
        guard !password.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !password.contains("\0") else { throw passwordRequired }
        try context.setPassword(password.precomposedStringWithCanonicalMapping)
    }
}
