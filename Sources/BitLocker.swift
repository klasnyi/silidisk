import Foundation

/// A partition locked with BitLocker. It stays open from the password of macOS on, so a mistake in the other password does not cost a
/// second window of the system. The password itself is not kept.
final class BitLocker {
    enum Problem: Int32, Error {
        /// It is not locked with BitLocker; the secret is wrong; Windows has not finished; an old or unknown way; its records are damaged.
        case plain, secret, unfinished, unknown, damaged
        fileprivate init?(_ code: Int32) {
            guard let i = [EFTYPE, EAUTH, EBUSY, ENOTSUP, EILSEQ].firstIndex(of: code) else { return nil }
            self.init(rawValue: Int32(i))
        }
    }
    let fd: Int32, size: Int64, sector: Int
    private var isReleased = false
    private(set) var key: UnsafeMutableRawPointer?
    /// What macOS gets back when the disk is let go.
    var after: (() -> Void)?

    /// Takes the descriptor of the partition over.
    init(_ fd: Int32, _ size: Int64, _ sector: Int) { (self.fd, self.size, self.sector) = (fd, size, sector) }
    deinit { release() }
    /// The key is forgotten and the disk is let go. Nobody may be reading it any more.
    func release() {
        guard !isReleased else { return }
        isReleased = true
        if let key { disks_forget_lock(key) }
        key = nil
        close(fd)
        if let after { DispatchQueue.global(qos: .userInitiated).async(execute: after) }
    }

    /// The password, or the 48 digits of the recovery key.
    func unlock(_ secret: String) throws {
        if let old = key { disks_forget_lock(old) }
        key = nil
        var why = [CChar](repeating: 0, count: 256)
        // Windows takes «й» as one character, and the field may give two.
        let code = disks_unlock(fd, 0, UInt64(size), UInt32(sector), secret.precomposedStringWithCanonicalMapping, &key, &why, why.count)
        if let problem = Problem(code) { throw problem }
        guard code == 0 else { throw Trouble.unchanged(nil) }
    }

    /// Whole sectors of what is behind the lock; any thread may ask.
    func read(_ at: Int64, _ to: UnsafeMutableRawBufferPointer) throws {
        var why = [CChar](repeating: 0, count: 256)
        guard let key, disks_read_locked(key, fd, 0, UInt64(at), to.baseAddress, to.count, &why, why.count) == 0 else { throw POSIXError(.EIO) }
    }
}
