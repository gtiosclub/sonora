//
//  ConnectedAppsView.swift
//  Sonora
//
//  Settings > Connected Apps. Lists the user's sessions with a Delete button each;
//  deleting goes through SessionDeletionService, which also takes back the session's
//  XP (and level), session badges, skill averages and session count.
//

import SwiftUI

struct ConnectedAppsView: View {
    @Environment(AuthManager.self) private var auth

    @State private var sessions: [Session] = []
    @State private var isLoading = true
    @State private var loadError: String?
    @State private var pendingDelete: Session?
    @State private var deletingID: String?
    @State private var resultMessage: String?
    @State private var deleteError: String?

    private var userID: String? { auth.userID }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                SonoraTopBar(title: "Connected Apps") { BackButton() } trailing: { Color.clear.frame(width: 44) }

                VStack(alignment: .leading, spacing: 4) {
                    Text("Your sessions")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(ProfilePalette.deepPlum)
                    Text("Deleting a session removes it from Past sessions and takes back its XP, session badges, and its effect on your skill averages.")
                        .font(.caption)
                        .foregroundStyle(ProfilePalette.secondaryText)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .glassCard(cornerRadius: 14, tint: ProfilePalette.sectionFill)

                content
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .fontDesign(.rounded)
        .background(ProfilePalette.softBeige.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .task { await load() }
        .refreshable { await load() }
        .alert("Delete session?", isPresented: deleteConfirmationShown, presenting: pendingDelete) { session in
            Button("Delete", role: .destructive) { Task { await delete(session) } }
            Button("Cancel", role: .cancel) { }
        } message: { session in
            Text("\(title(for: session)) will be permanently removed, along with its feedback and the XP, badges and score changes it earned. This can't be undone.")
        }
        .alert("Session deleted", isPresented: Binding(
            get: { resultMessage != nil }, set: { if !$0 { resultMessage = nil } })
        ) {
            Button("OK", role: .cancel) { }
        } message: {
            Text(resultMessage ?? "")
        }
        .alert("Couldn't delete session", isPresented: Binding(
            get: { deleteError != nil }, set: { if !$0 { deleteError = nil } })
        ) {
            Button("OK", role: .cancel) { }
        } message: {
            Text(deleteError ?? "")
        }
    }

    @ViewBuilder
    private var content: some View {
        if isLoading && sessions.isEmpty {
            ProgressView().padding(.top, 40)
        } else if let loadError, sessions.isEmpty {
            Text(loadError)
                .font(.footnote)
                .foregroundStyle(ProfilePalette.secondaryText)
                .padding(.top, 40)
        } else if sessions.isEmpty {
            Text("You don't have any sessions yet.")
                .font(.footnote)
                .foregroundStyle(ProfilePalette.secondaryText)
                .padding(.top, 40)
        } else {
            VStack(spacing: 10) {
                ForEach(sessions) { session in row(session) }
            }
        }
    }

    private func row(_ session: Session) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("\(session.mode.homeTitle) · \(session.dayText)")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(ProfilePalette.deepPlum)
                Text(title(for: session))
                    .font(.caption)
                    .foregroundStyle(ProfilePalette.secondaryText)
                    .lineLimit(1)
                Text(session.detailText(for: userID))
                    .font(.caption2)
                    .foregroundStyle(ProfilePalette.secondaryText)
            }
            Spacer()
            if deletingID == session.id {
                ProgressView()
                    .frame(width: 72)
            } else {
                Button(role: .destructive) { pendingDelete = session } label: {
                    Label("Delete", systemImage: "trash")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.red)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Capsule().fill(Color.red.opacity(0.08)))
                }
                .buttonStyle(.plain)
                .disabled(deletingID != nil)
                .accessibilityLabel("Delete \(session.mode.homeTitle) session from \(session.dayText)")
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(cornerRadius: 14)
    }

    private var deleteConfirmationShown: Binding<Bool> {
        Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } })
    }

    private func title(for session: Session) -> String {
        if let prompt = session.prompt?.trimmingCharacters(in: .whitespacesAndNewlines), !prompt.isEmpty {
            return prompt
        }
        return SessionTitles.cached(for: session.id) ?? "Untitled \(session.mode.homeTitle.lowercased())"
    }

    // MARK: - Actions

    private func load() async {
        guard let userID else { isLoading = false; return }
        isLoading = true
        do {
            sessions = try await SessionHistoryService.fetchCompletedSessions(userID: userID)
            loadError = nil
        } catch {
            loadError = "Couldn't load your sessions."
        }
        isLoading = false
    }

    private func delete(_ session: Session) async {
        guard let userID else { return }
        deletingID = session.id
        defer { deletingID = nil }
        do {
            let result = try await SessionDeletionService.delete(sessionID: session.id, userId: userID)
            sessions.removeAll { $0.id == session.id }
            resultMessage = summary(of: result)
        } catch {
            deleteError = error.localizedDescription
        }
    }

    private func summary(of result: SessionDeletionService.Result) -> String {
        var parts = ["\(result.xpRemoved) XP removed."]
        if !result.badgesRevoked.isEmpty {
            parts.append("Badge\(result.badgesRevoked.count == 1 ? "" : "s") removed: "
                         + result.badgesRevoked.map(\.name).joined(separator: ", ") + ".")
        }
        if result.postsDeleted > 0 {
            parts.append("\(result.postsDeleted) post\(result.postsDeleted == 1 ? "" : "s") about it deleted.")
        }
        return parts.joined(separator: " ")
    }
}
