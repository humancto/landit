import Foundation

enum UserDefaultsKey {
    static let videoQuality = "landit.videoQuality"
    static let defaultRecordingMode = "landit.defaultRecordingMode"
    static let recordingEnabled = "landit.recordingEnabled"
    static let audioQuality = "landit.audioQuality"
    /// Marketing version whose What's New sheet the user has already seen
    /// (or that was installed fresh and therefore needs no sheet).
    static let lastSeenWhatsNewVersion = "landit.whatsNew.lastSeenVersion"
    /// `Date` of the last successful scheduled database backup.
    static let lastDatabaseBackupAt = "landit.backup.lastAt"
    /// Description of the last scheduled backup failure; cleared on success.
    static let lastDatabaseBackupError = "landit.backup.lastError"
}
