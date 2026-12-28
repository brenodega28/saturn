import Foundation

extension SaturnHost {
    func registerEvalSuiteCommands() {
        let runner = EvalSuiteRunner(
            database: database, chatSession: chatSession, engine: engine, runtime: runtime, paths: paths,
            git: { [unowned self] in git },
            judge: { [unowned self] prompt, model in await judgeEval(prompt: prompt, model: model) },
            onProgress: { [unowned self] progress in server?.broadcast(.event(.evalProgress(progress))) }
        )
        runner.recoverInterrupted()
        router.register(EvalCommands.SuiteList.self) { [unowned self] command in
            let suite = try loadEvalSuite(repoPath: command.repoPath)
            return EvalCaseList(cases: suite.cases.map(\.summary))
        }
        router.register(EvalCommands.SuiteEstimate.self) { [unowned self] command in
            let suite = try loadEvalSuite(repoPath: command.repoPath)
            let cases = try evalCommand { try suite.cases(command.caseIDs) }
            return EvalSuiteRunner.estimate(cases, repeats: command.repeats, labels: suite.labels)
        }
        router.register(EvalCommands.SuiteRun.self) { [unowned self] command in
            let suite = try loadEvalSuite(repoPath: command.repoPath)
            let runID = try evalCommand {
                try runner.start(suite: suite, caseIDs: command.caseIDs, repeats: command.repeats, models: command.models ?? [:], judgeModel: command.judgeModel)
            }
            return EvalRunStarted(runID: runID)
        }
        router.register(EvalCommands.SuiteCancel.self) { command in
            try evalCommand { try runner.cancel(runID: command.runID) }
            return Done()
        }
        router.register(EvalCommands.SuiteRuns.self) { [unowned self] _ in
            try database.evalRuns().map { stored in (try? runner.run(id: stored.runID)).flatMap { $0 } ?? stored }
        }
        router.register(EvalCommands.SuiteResults.self) { command in
            guard let run = try runner.run(id: command.runID) else { throw CommandFailure.notFound("The eval run \(command.runID)") }
            return run
        }
        router.register(EvalCommands.SuiteExport.self) { [unowned self] command in
            guard let run = try runner.run(id: command.runID) else { throw CommandFailure.notFound("The eval run \(command.runID)") }
            guard run.state != .running else {
                throw CommandFailure(code: .invalidArguments, message: "The eval run \(run.runID) is still running. Export it once it ends.")
            }
            let previous = try database.evalRuns().first { $0.runID != run.runID && $0.state == .finished && $0.startedAt < run.startedAt }
            return try evalCommand {
                try EvalExport.write(run, previous: previous, repository: URL(fileURLWithPath: command.repoPath), version: command.version)
            }
        }
    }

    func loadEvalSuite(repoPath: String?) throws -> EvalSuite {
        if let repoPath = repoPath?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfBlank {
            return try evalCommand { try EvalCaseLoader.load(repository: URL(fileURLWithPath: repoPath)) }
        }
        let projects = try database.openProjects() + database.recentProjects(limit: 50)
        guard let project = projects.first(where: { $0.host == nil && $0.kind == .project && EvalCaseLoader.hasEvals($0.url) }) else {
            throw CommandFailure(code: .notFound, message: EvalSuiteError.noEvalsFolder.localizedDescription)
        }
        return try evalCommand { try EvalCaseLoader.load(repository: project.url) }
    }

    func judgeEval(prompt: String, model: String) async -> String? {
        guard let claude = runtime.claudeExecutable, let environment = try? runtime.launchEnvironment() else { return nil }
        let runner = CommandRunner(environment: environment)
        let arguments = [
            "-p", prompt, "--model", model, "--output-format", "text", "--tools", "",
            "--no-session-persistence", "--setting-sources", "", "--strict-mcp-config",
        ]
        let directory = FileManager.default.temporaryDirectory
        let result = await withTaskGroup(of: CommandResult?.self) { group in
            group.addTask { try? await runner.run(claude, arguments, in: directory) }
            group.addTask { try? await Task.sleep(for: .seconds(300)); return nil }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
        guard let result, result.succeeded else { return nil }
        return result.standardOutput
    }
}

@discardableResult
func evalCommand<T>(_ body: () throws -> T) throws -> T {
    do { return try body() } catch let error as EvalSuiteError {
        switch error {
        case .unknownRun, .unknownCase, .noEvalsFolder: throw CommandFailure(code: .notFound, message: error.localizedDescription)
        default: throw CommandFailure(code: .invalidArguments, message: error.localizedDescription)
        }
    }
}
