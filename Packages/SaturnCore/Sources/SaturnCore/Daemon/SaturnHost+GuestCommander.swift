import Foundation

extension SaturnHost {
    func registerGuestCommanderCommands() {
        let guest = GuestCommander(
            services: fleetServices, identity: identity, chatSession: chatSession,
            url: paths.root.appending(path: "guest-commander.json")
        )
        guest.install()
        chatSession.guest = guest
        remoteTasks.guest = guest

        router.register(ChatCommands.SetMachine.self) { [unowned self] command in
            _ = try requireChat(command.chatID)
            try await guest.setMachine(chatID: command.chatID, daemon: command.daemonID)
            return Done()
        }
        router.register(FleetOwnerCommands.Turn.self) { command in
            try await guest.runTurn(command, caller: CommandCaller.clientID)
            return Done()
        }
        router.register(FleetOwnerCommands.Event.self) { command in
            try guest.receive(command.event, homeChatID: command.homeChatID, caller: CommandCaller.clientID)
            return Done()
        }
        router.register(FleetOwnerCommands.Permission.self) { command in
            try guest.answer(command, caller: CommandCaller.clientID)
            return Done()
        }
        router.register(FleetOwnerCommands.Tool.self) { command in
            try await guest.runTool(command.tool, arguments: command.arguments, homeChatID: command.homeChatID, caller: CommandCaller.clientID)
        }
        router.register(FleetOwnerCommands.End.self) { command in
            try guest.end(command, caller: CommandCaller.clientID)
            return Done()
        }

        guard options.runsBackgroundLoops else { return }
        Task { [weak self, weak guest] in
            while let self, !self.isStopped, let guest {
                await guest.syncMachineTasks()
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }
}
