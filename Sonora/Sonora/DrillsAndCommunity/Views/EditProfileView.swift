//
//  EditProfileView.swift
//  Sonora
//
//  Created by Jocelyn Chen on 10/15/26.
//
//  VIEW: layout only. Reached from the pencil on Profile AND from Settings > Edit Profile.

import SwiftUI
import PhotosUI

struct EditProfileView: View {
    @StateObject private var viewModel: EditProfileViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var selectedItem: PhotosPickerItem?
    @State private var profilePhoto: UIImage?
    @State private var isUploadingPhoto = false
    @State private var photoError: String?

    init(viewModel: EditProfileViewModel) {
        _viewModel = StateObject(wrappedValue: viewModel)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                SonoraTopBar(title: "Edit Profile") {
                    BackButton(systemImage: "xmark")
                } trailing: {
                    Button { saveTapped() } label: {
                        Image(systemName: "checkmark")
                            .font(.title3.weight(.bold))
                            .foregroundStyle(.white)
                            .frame(width: 40, height: 40)
                            .background(RoundedRectangle(cornerRadius: 10).fill(ProfilePalette.calmGreen))
                    }
                    .disabled(!viewModel.canSave)
                    .opacity(viewModel.canSave ? 1 : 0.4)
                    .accessibilityLabel("Save changes")
                }

                avatar

                LabeledField(label: "Displayed Name:") {
                    TextField("Full name", text: $viewModel.fullName)
                        .textContentType(.name)
                }

                LabeledField(label: "Email:") {
                    TextField("Email", text: $viewModel.email)
                        .textContentType(.emailAddress)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }

                LabeledField(label: "Phone Number") {
                    TextField("Phone number", text: $viewModel.phoneNumber)
                        .textContentType(.telephoneNumber)
                        .keyboardType(.phonePad)
                }

                LabeledField(label: "Bio") {
                    TextField("Tell people about yourself", text: $viewModel.bio, axis: .vertical)
                        .lineLimit(4...8)
                }

                if let error = viewModel.errorMessage {
                    Text(error).font(.footnote).foregroundStyle(.red)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.interactively)
        .fontDesign(.rounded)
        .foregroundStyle(ProfilePalette.primaryText)
        .background(ProfilePalette.softBeige.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .navigationBarBackButtonHidden()
    }

    private func saveTapped() {
        Task {
            await viewModel.save()
            if viewModel.didSave { dismiss() }
        }
    }

    private var avatar: some View {
        ZStack(alignment: .bottomTrailing) {
            ProfileAvatar(initials: viewModel.initials, photo: profilePhoto)
            PhotosPicker(selection: $selectedItem, matching: .images) {
                Image(systemName: "pencil")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(ProfilePalette.deepPlum)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(ProfilePalette.softBeige))
                    .overlay(Circle().strokeBorder(ProfilePalette.deepPlum.opacity(0.4), lineWidth: 1))
            }
            .accessibilityLabel("Change photo")
            .offset(x: -6, y: -6)
        }
        .overlay {
            if isUploadingPhoto {
                ProgressView()
                    .tint(.white)
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(.black.opacity(0.35)))
            }
        }
        .task {
            profilePhoto = ProfilePhotoService.cached(for: viewModel.userId)
                ?? ProfilePhotoStore.load(for: viewModel.userId)
            if let remote = await ProfilePhotoService.photo(for: viewModel.userId) { profilePhoto = remote }
        }
        .alert("Couldn't save your photo", isPresented: Binding(
            get: { photoError != nil },
            set: { if !$0 { photoError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(photoError ?? "")
        }
        .onChange(of: selectedItem) { _, item in
            Task {
                guard let item,
                      let data = try? await item.loadTransferable(type: Data.self),
                      let image = UIImage(data: data) else { return }
                profilePhoto = image
                // Shown everywhere on this phone at once; uploaded so friends see it too.
                isUploadingPhoto = true
                defer { isUploadingPhoto = false }
                do {
                    try await ProfilePhotoService.upload(image, userId: viewModel.userId)
                } catch {
                    print("Profile photo upload failed: \(error)")
                    photoError = "It's saved on this phone, but friends won't see it yet. Check your connection and pick it again."
                }
            }
        }
    }

}

#Preview {
    EditProfileView(
        viewModel: EditProfileViewModel(
            profile: exampleUserProfile,
            repository: MockProfileRepository(profile: exampleUserProfile)
        )
    )
}
