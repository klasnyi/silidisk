import Foundation

/// A partition locked with BitLocker. It stays open from the password of macOS on, so a mistake in the other password does not cost a
/// second window of the system. The password itself is not kept.
final class BitLocker {
    enum Problem: Int32, Error {
        /// It is not locked with BitLocker; the secret is wrong; Windows has not finished; an old or unknown way; its records are damaged; there is no password on it.
        case plain, secret, unfinished, unknown, damaged, onlyKey
        /// The right secret, and macOS has not taken the disk; a disk that cannot be read; another one in its place; a FAT32 like any other.
        case notShown, unreadable, changed, ordinary
        fileprivate init?(_ code: Int32) {
            guard let i = [EFTYPE, EAUTH, EBUSY, ENOTSUP, EILSEQ, ENEEDAUTH].firstIndex(of: code) else { return nil }
            self.init(rawValue: Int32(i))
        }
    }
    let fd: Int32, size: Int64, sector: Int
    #if CHECKS
        var isPlain = false  // there is no lock, only the disk
        static var slow: () -> Void = {}  // the disk does not answer at once
    #endif
    private var isReleased = false, readers = pthread_rwlock_t()
    private(set) var key: UnsafeMutableRawPointer?
    private var first: [UInt8]?
    private func sector(_ at: Int64) -> [UInt8]? {
        var b = [UInt8](repeating: 0, count: self.sector)
        return pread(fd, &b, b.count, at) == b.count ? b : nil
    }
    /// The disk begins as it did when it was unlocked. Windows marks there what it has begun to unlock, and it may have had the disk while the Mac slept.
    var isSame: Bool { first == nil || sector(0) == first }
    /// What macOS gets back when the disk is let go.
    var after: (() -> Void)?

    /// Takes the descriptor of the partition over.
    init(_ fd: Int32, _ size: Int64, _ sector: Int) {
        (self.fd, self.size, self.sector) = (fd, size, sector)
        pthread_rwlock_init(&readers, nil)
    }
    deinit {
        release()
        pthread_rwlock_destroy(&readers)
    }
    /// The key is forgotten and the disk is let go. If somebody still waits for a disk that does not answer, that happens when nobody does.
    func release() {
        guard letGo(), let after else { return }
        // Whoever quits waits for it on a thread of its own.
        if Thread.isMainThread { DispatchQueue.global(qos: .userInitiated).async(execute: after) } else { after() }
    }

    private func letGo() -> Bool {
        guard pthread_rwlock_trywrlock(&readers) == 0 else { return false }
        defer { pthread_rwlock_unlock(&readers) }
        guard !isReleased else { return false }
        isReleased = true
        if let key { disks_forget_lock(key) }
        key = nil
        close(fd)
        return true
    }

    /// The password, or the 48 digits of the recovery key.
    func unlock(_ secret: String) throws {
        if let old = key { disks_forget_lock(old) }
        key = nil
        var why = [CChar](repeating: 0, count: 256)
        // Windows takes «й» as one character, and the field may give two.
        let code = disks_unlock(fd, 0, UInt64(size), UInt32(sector), secret.precomposedStringWithCanonicalMapping, &key, &why, why.count)
        if let problem = Problem(code) { throw problem }
        first = sector(0)
        guard code == 0, first != nil else { throw Problem.unreadable }
    }

    /// Whole sectors of what is behind the lock; any thread may ask.
    func read(_ at: Int64, _ to: UnsafeMutableRawBufferPointer) throws {
        pthread_rwlock_rdlock(&readers)
        defer { pthread_rwlock_unlock(&readers) }
        #if CHECKS
            Self.slow()
            if isPlain { guard pread(fd, to.baseAddress, to.count, at) == to.count else { throw POSIXError(.EIO) }; return }
        #endif
        var why = [CChar](repeating: 0, count: 256)
        guard let key, disks_read_locked(key, fd, 0, UInt64(at), to.baseAddress, to.count, &why, why.count) == 0 else { throw POSIXError(.EIO) }
    }
    /// The key stays as long as the engine looks at it; nil: it is forgotten already.
    func withKey<T>(_ use: (UnsafeMutableRawPointer?) throws -> T) rethrows -> T {
        pthread_rwlock_rdlock(&readers)
        defer { pthread_rwlock_unlock(&readers) }
        return try use(key)
    }

    /// For the files on NTFS: the same disk, open once more.
    func share() throws -> Int32 {
        pthread_rwlock_rdlock(&readers)
        defer { pthread_rwlock_unlock(&readers) }
        guard key != nil, case let new = dup(fd), new >= 0 else { throw Trouble.gone }
        return new
    }
}
