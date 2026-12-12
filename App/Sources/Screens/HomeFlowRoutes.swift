/// Home's navigation tokens, kept apart from HomeFlow's own file
/// (EditorFlowView.swift), which is near swiftlint's file length limit.
extension HomeFlow {
    /// Navigation token for the recently-deleted bin.
    struct TrashRoute: Hashable {}

    /// Navigation tokens for the Settings and Profile screens.
    enum AccountRoute: Hashable {
        case settings, appearance, language, profile
    }

    /// Navigation token for the star jar.
    struct StarJarRoute: Hashable {}
}
