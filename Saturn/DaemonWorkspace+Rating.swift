import Foundation
import SaturnCore

extension DaemonWorkspace {
    func rerateRepo(_ chat: Chat) {
        guard let chatID = chat.id else { return }
        dispatch("Couldn’t re-rate the repo", key: ActionKey.rerate(chat), ChatCommands.RerateRepo(chatID: chatID))
        chatRevision += 1
    }

    @discardableResult
    func startFixChats(ratingID: Int64, fixIDs: [String]) async -> [Int64] {
        let chats = await command("Couldn’t start the fix chats", ChatCommands.StartFixChats(ratingID: ratingID, fixIDs: fixIDs)) ?? []
        chatRevision += 1
        return chats
    }

    func repoRatingDetail(_ ratingID: Int64) async -> RepoRatingDetail? {
        await command("Couldn’t open the report", ChatCommands.RepoRating(ratingID: ratingID))
    }

    func openChat(id: Int64) {
        guard let chat = try? database.task(id: id) else { return }
        openChat(chat)
    }
}
