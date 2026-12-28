import PhotosUI
import SwiftUI

/// 修改个人资料的底部弹层：大头像、名字输入框、只读的用户名、说明文字、保存与取消。
///
/// 只提交有变化的字段。用户名同时是登录标识，暂不开放修改，只展示并支持长按复制；
/// 后续若开放，需由服务端控制修改频率，见 `docs/todos/2026-10-18-auth-profile-todo.md`。
/// 点击头像可从相册选图，选好先进裁剪页（`AvatarCropView`）调位置和大小，裁好在本地预览，点保存时才交给 yado_hub；头像和昵称都由 hub 审核通过后写进 Logto，
/// 没通过时停在弹层上提示换一张图或换个名字。
struct ProfileEditView: View {
    @Environment(\.locale) private var locale
    @Environment(\.dismiss) private var dismiss
    @Environment(AuthStore.self) private var authStore

    /// 打开弹层时的资料快照，用于判断哪些字段有变化。
    private let original: AccountProfile

    /// 名字输入框内容。
    @State private var name: String
    @State private var isSaving = false
    /// 最近一次选图或保存失败的原因，显示在保存按钮上方。
    @State private var error: ProfileUpdateError?

    /// 相册选择器当前选中的图片。
    @State private var avatarSelection: PhotosPickerItem?
    /// 新头像处理后的 JPEG 数据，保存时上传；nil 表示头像未修改。
    @State private var pendingAvatarData: Data?
    /// 新头像的本地预览。
    @State private var pendingAvatarPreview: UIImage?
    /// 本次弹层中已保存成功的头像地址；之后改昵称失败、再点保存时不再重复上传。
    @State private var uploadedAvatarURL: URL?
    /// 是否正在读取选中的图片，或正在处理裁好的图片。
    @State private var isPreparingAvatar = false
    /// 正在裁剪的图片；不为 nil 时盖上裁剪页。
    @State private var croppingAvatar: CroppingAvatar?

    /// 弹层内容的实际高度，用作弹层高度，让弹层刚好包住内容而不是铺满全屏。
    @State private var contentHeight: CGFloat = 560

    /// 交给裁剪页的一张图片；每次选图都是新的一份。
    private struct CroppingAvatar: Identifiable {
        let id = UUID()
        let image: UIImage
    }

    /// 名字输入框是否聚焦，保存时收起键盘。
    @FocusState private var isNameFocused: Bool

    /// 以当前资料初始化输入框。
    init(profile: AccountProfile) {
        original = profile
        _name = State(initialValue: profile.name ?? "")
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                avatarSection
                    .padding(.top, 32)
                    .padding(.bottom, 24)

                VStack(alignment: .leading, spacing: 22) {
                    field("profile.edit.name.title") {
                        TextField(text("profile.edit.name.placeholder"), text: $name)
                            .textContentType(.nickname)
                            .submitLabel(.done)
                            .focused($isNameFocused)
                            .onSubmit(save)
                            .accessibilityIdentifier("profile-edit-name")
                    }

                    field("profile.edit.username.title") {
                        usernameValue
                    }
                }

                Text(text("profile.edit.footnote"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.top, 24)
                    .padding(.horizontal, 12)

                if let message = validationMessage ?? error.map({ text($0.localizationKey) }) {
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.center)
                        .padding(.top, 12)
                        .accessibilityIdentifier("profile-edit-error")
                }

                saveButton
                    .padding(.top, 24)

                Button(text("common.cancel")) {
                    dismiss()
                }
                .font(.body.weight(.medium))
                .foregroundStyle(.primary)
                .padding(.vertical, 14)
                .frame(maxWidth: .infinity)
                .disabled(isSaving)
                .accessibilityIdentifier("profile-edit-cancel")
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 8)
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.height
            } action: { height in
                contentHeight = height
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .scrollBounceBehavior(.basedOnSize)
        .paperPage()
        // 高度随内容变化（如出现错误提示时自动长高）；超过屏幕时系统会截到最大高度，内容可滚动
        .presentationDetents([.height(contentHeight)])
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(isSaving || hasChanges)
        .onChange(of: name) { error = nil }
        .onChange(of: avatarSelection) { _, item in
            loadAvatar(from: item)
        }
        .fullScreenCover(item: $croppingAvatar) { cropping in
            AvatarCropView(image: cropping.image) {
                croppingAvatar = nil
            } onCrop: { image in
                croppingAvatar = nil
                prepareAvatar(image)
            }
            .ignoresSafeArea()
        }
    }

    // MARK: - 子视图

    /// 头像区域：可更换时包一层相册选择器并显示相机角标，否则只展示。
    @ViewBuilder
    private var avatarSection: some View {
        if authStore.canChangeAvatar {
            PhotosPicker(selection: $avatarSelection, matching: .images, photoLibrary: .shared()) {
                avatarImage
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: "camera.fill")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(Color(.onAccent))
                            .frame(width: 32, height: 32)
                            .background(Circle().fill(Color.accentColor))
                            .overlay(Circle().strokeBorder(Color(.paperBackground), lineWidth: 2))
                    }
                    .overlay {
                        if isPreparingAvatar {
                            ProgressView()
                        }
                    }
            }
            .buttonStyle(.plain)
            .disabled(isSaving || isPreparingAvatar)
            .accessibilityLabel(text("profile.avatar.change"))
            .accessibilityIdentifier("profile-edit-avatar")
        } else {
            avatarImage
        }
    }

    /// 头像图片：有新选的图片时显示本地预览，否则显示 `AuthStore` 里最新保存的头像。
    ///
    /// 不能只用打开弹层时的 `original` 快照：头像已保存成功、再选的图片被拒时，预览会被清掉，此时应显示刚保存的新头像。
    @ViewBuilder
    private var avatarImage: some View {
        if let pendingAvatarPreview {
            Image(uiImage: pendingAvatarPreview)
                .resizable()
                .scaledToFill()
                .frame(width: 112, height: 112)
                .clipShape(Circle())
        } else {
            ProfileAvatarView(url: authStore.profile?.avatarURL ?? original.avatarURL, size: 112)
        }
    }

    /// 只读的用户名：与输入框同样的胶囊外观，文字置灰并带锁形图标，表示不可修改；长按可复制。
    private var usernameValue: some View {
        HStack(spacing: 12) {
            if let username = original.username, !username.isEmpty {
                Text(verbatim: username)
                    .textSelection(.enabled)
            } else {
                Text(text("profile.edit.username.unset"))
            }

            Spacer(minLength: 0)

            Image(systemName: "lock.fill")
                .font(.subheadline)
                .accessibilityHidden(true)
        }
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .accessibilityElement(children: .combine)
        .accessibilityHint(text("profile.edit.username.readonly_hint"))
        .accessibilityIdentifier("profile-edit-username")
    }

    /// 保存按钮；没有改动时是灰的，保存中显示转圈。
    private var saveButton: some View {
        Button(text("profile.edit.save"), action: save)
            .buttonStyle(InkCapsuleButtonStyle(isLoading: isSaving))
            .disabled(!canSave)
            .accessibilityIdentifier("profile-edit-save")
    }

    /// 标题加胶囊输入框的一组字段。
    private func field<Content: View>(_ titleKey: String, @ViewBuilder input: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(text(titleKey))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .padding(.leading, 20)

            input()
                .profileCapsuleField()
                .disabled(isSaving)
        }
    }

    // MARK: - 状态

    /// 去掉首尾空白后的名字；空字符串表示清空昵称。
    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 名字变化：外层 nil 表示未变，内层 nil 表示清空。
    private var nameChange: String?? {
        let newValue: String? = trimmedName.isEmpty ? nil : trimmedName
        let oldValue = original.name?.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedOld: String? = (oldValue?.isEmpty ?? true) ? nil : oldValue
        return newValue == normalizedOld ? .none : .some(newValue)
    }

    /// 是否有未保存的修改。
    private var hasChanges: Bool {
        nameChange != nil || pendingAvatarData != nil
    }

    /// 本地即可判断的输入问题；没有问题时为 nil。
    private var validationMessage: String? {
        if trimmedName.count > AccountProfile.nameMaxLength {
            return text("profile.edit.error.name_too_long")
        }
        return nil
    }

    /// 有修改、输入合法、图片已处理完且不在保存中时才允许保存。
    private var canSave: Bool {
        hasChanges && validationMessage == nil && !isSaving && !isPreparingAvatar
    }

    // MARK: - 操作

    /// 点击保存：收起键盘后提交。
    private func save() {
        guard canSave else { return }
        isNameFocused = false
        submit()
    }

    /// 读取相册选中的图片，解码好后打开裁剪页。
    ///
    /// 选择器随即清空：在裁剪页点取消后，再选同一张图也能收到变化。
    private func loadAvatar(from item: PhotosPickerItem?) {
        guard let item else { return }
        avatarSelection = nil
        runAvatarTask {
            guard let raw = try await item.loadTransferable(type: Data.self) else {
                throw ProfileUpdateError.invalidImage
            }
            // 解码较耗时，放到后台执行，避免卡住弹层动画
            let image = try await Task.detached(priority: .userInitiated) {
                try AvatarImageProcessor.decodeForCropping(raw)
            }.value
            croppingAvatar = CroppingAvatar(image: image)
        }
    }

    /// 把裁好的图片处理成待上传的 JPEG 和本地预览。
    private func prepareAvatar(_ image: UIImage) {
        runAvatarTask {
            let jpeg = try await Task.detached(priority: .userInitiated) {
                try AvatarImageProcessor.process(image)
            }.value
            pendingAvatarData = jpeg
            pendingAvatarPreview = UIImage(data: jpeg)
            uploadedAvatarURL = nil
        }
    }

    /// 执行一步头像处理：期间头像上转圈、不能保存，失败时把原因显示在保存按钮上方。
    private func runAvatarTask(_ operation: @escaping () async throws -> Void) {
        isPreparingAvatar = true
        error = nil
        Task {
            defer { isPreparingAvatar = false }
            do {
                try await operation()
            } catch let updateError as ProfileUpdateError {
                error = updateError
            } catch {
                self.error = .invalidImage
            }
        }
    }

    /// 提交修改，成功后关闭弹层，失败时在按钮上方提示原因。
    ///
    /// 有新头像时先交给 hub 保存，再保存昵称；每一步都由 hub 审核后写进 Logto。
    /// 头像已保存成功、昵称失败时，再点保存只重试昵称，不重复上传头像。
    private func submit() {
        let nameChange = nameChange
        let avatarData = pendingAvatarData
        isSaving = true
        error = nil
        Task {
            defer { isSaving = false }
            do {
                if let avatarData, uploadedAvatarURL == nil {
                    uploadedAvatarURL = try await authStore.uploadAvatar(jpegData: avatarData)
                }
                if let nameChange {
                    try await authStore.updateName(nameChange)
                }
                dismiss()
            } catch let updateError as ProfileUpdateError {
                if updateError == .avatarRejected {
                    // 没通过审核的图片再传一次结果也一样：撤掉预览，让用户重新选
                    discardPendingAvatar()
                }
                error = updateError
            } catch {
                self.error = .saveFailed
            }
        }
    }

    /// 撤掉选中的新头像，回到当前头像。
    private func discardPendingAvatar() {
        pendingAvatarData = nil
        pendingAvatarPreview = nil
        uploadedAvatarURL = nil
    }

    /// 按应用当前语言解析 String Catalog 文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}

/// 圆形头像：有头像地址时加载网络图片，没有或加载失败时显示系统人像图标。
struct ProfileAvatarView: View {
    /// 头像地址；nil 时直接显示占位图标。
    let url: URL?
    /// 头像直径。
    let size: CGFloat

    var body: some View {
        Group {
            if let url {
                AsyncImage(url: url) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else {
                        placeholder
                    }
                }
            } else {
                placeholder
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }

    /// 无头像时的占位：主题色人像图标。
    private var placeholder: some View {
        Image(systemName: "person.crop.circle.fill")
            .resizable()
            .scaledToFit()
            .fontWeight(.light)
            .foregroundStyle(Color.accentColor)
    }
}

#Preview {
    Color.clear
        .sheet(isPresented: .constant(true)) {
            ProfileEditView(profile: AccountProfile(name: "Yado", username: "yado_async"))
                .environment(AuthStore())
        }
}
