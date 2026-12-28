import Foundation

extension EvalConfigTag {
    public static var runningVersion: String { SaturnProtocol.displayVersion(build: DaemonBuild.own) }

    public static func current(
        crew: PipelineCrew, workers: [SpecWorker], config: ProjectConfig, repository: URL, saturnVersion: String = runningVersion
    ) -> EvalConfigTag {
        let pipeline = DeliveryPipeline(crew: crew)
        return EvalConfigTag(
            saturnVersion: saturnVersion,
            promptHash: promptHash(pipeline: pipeline, workers: workers, config: config, repository: repository),
            models: models(crew: crew, workers: workers, config: config)
        )
    }

    static func promptHash(pipeline: DeliveryPipeline, workers: [SpecWorker], config: ProjectConfig, repository: URL) -> String {
        var parts: [String: String] = ["pipeline-guide": DeliveryPipeline.guide]
        let kinds = Set(pipeline.steps.compactMap(\.agent) + workers.map { kind(of: $0, config: config) })
        for kind in kinds {
            parts["role:\(kind.rawValue)"] = encoded(withoutModel(config.role(for: kind)))
            for doc in config.docs(for: kind) {
                parts["doc:\(kind.rawValue):\(doc.id)"] = guideText(doc, repository: repository)
            }
        }
        let profileIDs = Set(pipeline.steps.compactMap(\.profile) + workers.map(\.role))
        for id in profileIDs {
            if let profile = config.agentProfile(id) { parts["profile:\(id)"] = encoded(withoutModel(profile)) }
        }
        for step in pipeline.steps where !step.instructions.isEmpty {
            parts["step:\(step.id)"] = step.instructions
        }
        let material = parts.keys.sorted().map { "\($0)\n\(parts[$0] ?? "")" }.joined(separator: "\n\u{1E}\n")
        return SHA256Digest.hex(of: Data(material.utf8))
    }

    static func models(crew: PipelineCrew, workers: [SpecWorker], config: ProjectConfig) -> [String: String] {
        var models = [AgentKind.pilot.rawValue: config.role(for: .pilot).model]
        guard !workers.isEmpty else {
            models[AgentKind.builder.rawValue] = config.agentProfile(crew.builder)?.model ?? config.role(for: .builder).model
            for checker in crew.checkers {
                models[checker.name] = checker.model ?? config.agentProfile(checker.role)?.model ?? config.role(for: .checker).model
            }
            return models
        }
        for worker in workers {
            models[worker.name] = worker.model ?? config.agentProfile(worker.role)?.model ?? config.role(for: kind(of: worker, config: config)).model
        }
        return models
    }

    static func kind(of worker: SpecWorker, config: ProjectConfig) -> AgentKind {
        config.agentProfile(worker.role)?.kind ?? worker.kind
    }

    static func guideText(_ doc: DocEntry, repository: URL) -> String {
        if let path = doc.path {
            let contents = SkillLibrary.file(path, in: repository).flatMap { try? String(contentsOf: $0, encoding: .utf8) }
            return "\(path)\n\(contents ?? "")"
        }
        return doc.prompt ?? ""
    }

    static func withoutModel(_ role: RoleDefinition) -> RoleDefinition {
        var role = role
        role.model = ""
        return role
    }

    static func withoutModel(_ profile: AgentProfile) -> AgentProfile {
        var profile = profile
        profile.model = nil
        return profile
    }

    static func encoded<T: Encodable>(_ value: T) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return (try? encoder.encode(value)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }
}

extension AppDatabase {
    func tagConfig(of run: Run, crew: PipelineCrew, workers: [SpecWorker], config: ProjectConfig, repository: URL) {
        guard let runId = run.id else { return }
        let tag = EvalConfigTag.current(crew: crew, workers: workers, config: config, repository: repository)
        FailureLog.attempt("tag the run's config") { try setConfigTag(tag, runId: runId) }
    }
}
