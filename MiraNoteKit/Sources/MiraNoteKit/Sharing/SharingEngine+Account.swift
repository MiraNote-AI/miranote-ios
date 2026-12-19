import Foundation

/// Shared collections belong to one account (design.md 4.4): sign-out and
/// Delete account wipe them, and another account signing in starts
/// empty. An ended sign-in keeps them: the same writer signs in again,
/// and their unsent writes wait for it. The journal is never touched.
extension SharingEngine {
    /// Hears the account's sign-in, sign-out and deletion.
    public func attach(to account: Account) {
        account.onAccountChange = { [weak self] change in self?.accountChanged(change) }
    }

    public func accountChanged(_ change: AccountChange) {
        switch change {
        case .signedIn(let userID):
            if let owner = library.accountID, owner != userID { wipe() }
            // An ended sign-in paused the outbox: it goes on.
            kick()
        case .signedOut, .deleted:
            wipe()
        }
    }

    /// `Documents/Shared/` goes, the outbox with it, and nothing started
    /// before records anything after.
    public func wipe() {
        generation += 1
        wake?.cancel()
        wake = nil
        watching?.cancel()
        watching = nil
        watchedCollection = nil
        readerPage = nil
        openEdit = nil
        presence?.stop()
        mergeNotices = []
        mergedSavers = [:]
        editing = [:]
        lastPull = nil
        pullNotBefore = nil
        pullAgain = false
        store.wipe()
        library = SharedLibrary()
    }

    /// At launch: a library left by another account than the one signed
    /// in goes. Signed out, it stays for whoever signs in next to decide.
    func wipeIfNotTheSignedInAccount() {
        guard let me = accountID(), let owner = library.accountID, owner != me else { return }
        wipe()
    }
}
