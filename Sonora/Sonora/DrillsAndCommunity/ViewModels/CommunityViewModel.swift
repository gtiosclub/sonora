//
//  CommunityViewModel.swift
//  Sonora
//

import Foundation
import Observation

/// The Community tab: a friends leaderboard (XP this week) and the friend activity feed.
@MainActor
@Observable
final class CommunityViewModel {
    enum LoadState { case loading, loaded, failed }

    @ObservationIgnored let postService: any PostServicing

    private(set) var leaderboard: Leaderboard?
    private(set) var leaderboardFailed = false
    private(set) var feed: [Post] = []
    private(set) var feedState: LoadState = .loading
    /// Friends only, or everyone's public posts too. Changing it reloads the feed.
    var feedScope: FeedScope = .friends
    var errorMessage: String?

    init(postService: any PostServicing) {
        self.postService = postService
    }

    func load(userId: String) async {
        await loadLeaderboard(userId: userId)
        await loadFeed()
    }

    func loadLeaderboard(userId: String) async {
        do {
            let friendIds = try await LeaderboardService.friendIds(for: userId)
            leaderboard = try await LeaderboardService.load(
                period: .weekly, scope: .friends, userId: userId, friendIds: friendIds
            )
            leaderboardFailed = false
        } catch {
            print("Community leaderboard failed: \(error)")
            leaderboardFailed = leaderboard == nil
        }
    }

    func loadFeed() async {
        if feed.isEmpty { feedState = .loading }
        let scope = feedScope
        do {
            let posts = try await postService.feed(limit: 50, scope: scope)
            guard scope == feedScope else { return }   // switched again meanwhile
            feed = posts
            feedState = .loaded
        } catch {
            print("Feed failed: \(error)")
            feedState = feed.isEmpty ? .failed : .loaded
        }
    }

    /// The top 3, plus the user's own row if they're further down.
    var leaderboardRows: [LeaderboardEntry] {
        guard let leaderboard else { return [] }
        var rows = Array(leaderboard.entries.prefix(3))
        if !rows.contains(where: { $0.userId == leaderboard.currentUser.userId }) {
            rows.append(leaderboard.currentUser)
        }
        return rows
    }

    // MARK: Actions

    /// Updates the count straight away, then saves; undone if saving fails.
    func toggleCheer(_ post: Post, userId: String) async {
        let wasCheered = post.cheers.contains(userId)
        setCheer(postId: post.id, userId: userId, on: !wasCheered)
        do {
            _ = try await postService.toggleCheer(postId: post.id)
        } catch {
            setCheer(postId: post.id, userId: userId, on: wasCheered)
            errorMessage = "Couldn't save your cheer. Try again."
        }
    }

    /// Removes the post straight away; puts it back if deleting fails.
    func delete(_ post: Post) async {
        guard let index = feed.firstIndex(where: { $0.id == post.id }) else { return }
        feed.remove(at: index)
        do {
            try await postService.deletePost(id: post.id)
        } catch PostError.notFound {
            // Already gone (e.g. deleted on another device): nothing to undo.
        } catch {
            print("Deleting post \(post.id) failed: \(error)")
            feed.insert(post, at: min(index, feed.count))
            errorMessage = "Couldn't delete the post. \(error.localizedDescription)"
        }
    }

    /// Switches between friends and everyone, and reloads.
    func setFeedScope(_ scope: FeedScope) async {
        guard scope != feedScope else { return }
        feedScope = scope
        feed = []
        feedState = .loading
        await loadFeed()
    }

    /// A new post from the composer goes straight to the top.
    func didPost(_ post: Post) {
        feed.insert(post, at: 0)
        feedState = .loaded
    }

    /// Keeps a card's comment count in step with the comments sheet.
    func changeCommentCount(postId: String, by delta: Int) {
        guard let i = feed.firstIndex(where: { $0.id == postId }) else { return }
        feed[i].commentCount = max(0, feed[i].commentCount + delta)
    }

    private func setCheer(postId: String, userId: String, on: Bool) {
        guard let i = feed.firstIndex(where: { $0.id == postId }) else { return }
        feed[i].cheers.removeAll { $0 == userId }
        if on { feed[i].cheers.append(userId) }
    }
}
