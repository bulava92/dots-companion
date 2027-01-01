import Foundation
import SwiftUI

enum AIOrchestratorStepStatus: Equatable {
    case queued
    case running
    case done
    case failed(String)
}

struct AIOrchestratorStep: Identifiable, Equatable {
    let id: UUID
    let role: String
    let targetRequested: String
    let route: AIRouteBinding
    var status: AIOrchestratorStepStatus
    var output: String
    var durationMs: Int?

    var routeShortLabel: String {
        "\(route.provider.shortName) · \(route.model)"
    }
}

struct AIOrchestratorResult {
    let response: AIBrainResponse
    let planSummary: String
    let steps: [AIOrchestratorStep]
    let orchestratorRoute: AIRouteBinding
}

struct AIWorkerCatalogEntry {
    let alias: String
    let route: AIRouteBinding
    let capabilities: String
    let supportsVision: Bool
}

@MainActor
struct AIWorkerCatalog {
    let entries: [AIWorkerCatalogEntry]
    let fastRoute: AIRouteBinding
    let visionRoute: AIRouteBinding
    let deepRoute: AIRouteBinding
    let defaultRoute: AIRouteBinding

    static func build(from customStore: AIConfigStore? = nil) -> AIWorkerCatalog {
        let store = customStore ?? AIConfigStore.shared
        let defaultRoute = store.config.defaultRoute
        let fastRoute = store.resolvedRoute(for: .quickAsk)
        let visionRoute = store.resolvedRoute(for: .vision)
        let deepRoute = store.resolvedRoute(for: .deep)

        var entries: [AIWorkerCatalogEntry] = []
        var seenRoutes = Set<String>()

        func routeKey(_ r: AIRouteBinding) -> String {
            "\(r.provider.rawValue)::\(r.model)"
        }

        func addSlot(alias: String, route: AIRouteBinding, note: String) {
            guard store.isProviderReady(route.provider) else { return }
            let caps = Self.describeCapabilities(provider: route.provider, model: route.model, slotNote: note)
            entries.append(AIWorkerCatalogEntry(
                alias: alias,
                route: route,
                capabilities: caps.text,
                supportsVision: caps.vision
            ))
            seenRoutes.insert(routeKey(route))
        }

        addSlot(alias: "fast", route: fastRoute, note: "configured for quick/cheap tasks")
        addSlot(alias: "vision", route: visionRoute, note: "configured for images/PDF")
        addSlot(alias: "deep", route: deepRoute, note: "configured for deep reasoning/code")

        for provider in AIProviderKind.allCases where store.isProviderReady(provider) {
            let models = store.availableModels(for: provider)
            var picks: [String] = []
            if let fastM = Self.pickFastModel(in: models, provider: provider) {
                picks.append(fastM)
            }
            if let deepM = Self.pickDeepModel(in: models, provider: provider), !picks.contains(deepM) {
                picks.append(deepM)
            }
            if picks.isEmpty, let first = models.first {
                picks.append(first)
            }
            for m in picks.prefix(2) {
                let r = AIRouteBinding(provider: provider, model: m)
                let rk = routeKey(r)
                if seenRoutes.contains(rk) { continue }
                seenRoutes.insert(rk)
                let caps = Self.describeCapabilities(provider: provider, model: m, slotNote: nil)
                entries.append(AIWorkerCatalogEntry(
                    alias: "\(provider.rawValue):\(m)",
                    route: r,
                    capabilities: caps.text,
                    supportsVision: caps.vision
                ))
            }
        }

        return AIWorkerCatalog(
            entries: entries,
            fastRoute: fastRoute,
            visionRoute: visionRoute,
            deepRoute: deepRoute,
            defaultRoute: defaultRoute
        )
    }

    var shortSummary: String {
        var names: [String] = []
        for e in entries {
            let name = e.route.provider.shortName
            if !names.contains(name) { names.append(name) }
        }
        return names.prefix(4).joined(separator: ", ")
    }

    func promptTable() -> String {
        var lines: [String] = []
        for e in entries {
            lines.append("- \(e.alias) -> \(e.route.provider.rawValue):\(e.route.model) (\(e.capabilities))")
        }
        if lines.isEmpty {
            lines.append("- fast -> \(fastRoute.provider.rawValue):\(fastRoute.model)")
        }
        return lines.joined(separator: "\n")
    }

    func resolve(target: String, needsVision: Bool, customStore: AIConfigStore? = nil) -> AIRouteBinding {
        let store = customStore ?? AIConfigStore.shared
        let clean = target.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = clean.lowercased()

        if needsVision {
            if let exact = matchExact(clean, store: store), Self.supportsVision(exact.provider, exact.model) {
                return exact
            }
            if let visEntry = entries.first(where: { $0.supportsVision && store.isProviderReady($0.route.provider) }) {
                return visEntry.route
            }
            return visionRoute
        }

        switch lower {
        case "", "fast", "quick", "cheap":
            return fastRoute
        case "vision", "image", "pdf":
            return visionRoute
        case "deep", "reasoning", "code", "strong":
            return deepRoute
        default:
            if let exact = matchExact(clean, store: store) {
                return exact
            }
            if let byEntry = entries.first(where: {
                $0.alias.lowercased() == lower ||
                "\($0.route.provider.rawValue):\($0.route.model)".lowercased() == lower ||
                $0.route.model.lowercased() == lower
            }) {
                return byEntry.route
            }
            return fastRoute
        }
    }

    private func matchExact(_ raw: String, store: AIConfigStore) -> AIRouteBinding? {
        let parts = raw.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return nil }
        let pStr = parts[0].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let mStr = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !mStr.isEmpty else { return nil }
        guard let provider = AIProviderKind.allCases.first(where: {
            $0.rawValue.lowercased() == pStr || $0.shortName.lowercased() == pStr
        }), store.isProviderReady(provider) else { return nil }
        return AIRouteBinding(provider: provider, model: mStr)
    }

    static func supportsVision(_ provider: AIProviderKind, _ model: String) -> Bool {
        let m = model.lowercased()
        switch provider {
        case .gemini, .openai, .claude, .agyCLI, .codexCLI:
            return true
        case .claudeCLI:
            return true
        case .deepseek:
            return m.contains("vl") || m.contains("vision")
        case .custom:
            return m.contains("vision") || m.contains("vl") || m.contains("llava") || m.contains("pixtral")
        }
    }

    private static func pickFastModel(in models: [String], provider: AIProviderKind) -> String? {
        let fastHints = ["flash", "lite", "mini", "luna", "haiku", "hydrogen"]
        if let m = models.first(where: { id in fastHints.contains(where: { id.lowercased().contains($0) }) }) {
            return m
        }
        return provider.defaultFastModel
    }

    private static func pickDeepModel(in models: [String], provider: AIProviderKind) -> String? {
        let deepHints = ["opus", "astra", "sol", "neon", "v4-pro", "pro", "sonnet", "reasoner"]
        if let m = models.first(where: { id in deepHints.contains(where: { id.lowercased().contains($0) }) }) {
            return m
        }
        return provider.defaultDeepModel
    }

    private static func describeCapabilities(
        provider: AIProviderKind,
        model: String,
        slotNote: String?
    ) -> (text: String, vision: Bool) {
        let m = model.lowercased()
        let vision = supportsVision(provider, model)
        var tags: [String] = []

        if ["flash", "lite", "mini", "luna", "haiku", "hydrogen"].contains(where: { m.contains($0) }) {
            tags.append("fast & low-cost: translation, summaries, extraction, drafts")
        } else if ["opus", "astra", "sol", "neon", "v4-pro", "pro", "reasoner", "sonnet"].contains(where: { m.contains($0) }) {
            tags.append("strong reasoning, code, architecture, verification")
        } else {
            tags.append("general assistant")
        }

        if provider == .codexCLI {
            tags.append("coding specialist CLI")
        } else if provider == .claudeCLI {
            tags.append("Claude Code CLI")
        } else if provider == .agyCLI {
            tags.append("AGY CLI")
        }

        if vision {
            tags.append("supports images/PDF")
        }
        if let slotNote, !slotNote.isEmpty {
            tags.append(slotNote)
        }
        return (tags.joined(separator: "; "), vision)
    }
}

struct AIOrchestratorPlanPayload: Decodable {
    struct Subtask: Decodable {
        let role: String?
        let target: String?
        let instruction: String?
        let input: String?
        let include_attachment: Bool?
    }

    let direct: Bool?
    let plan: String?
    let subtasks: [Subtask]?
}

@MainActor
final class AIOrchestrator {
    static let shared = AIOrchestrator()
    private init() {}

    func run(
        prompt: String,
        routeOverride: AIRouteBinding? = nil,
        attachment: AIFileAttachment? = nil,
        history: [AIChatTurn] = [],
        enableTools: Bool = true,
        delegate: CompanionDelegate? = nil,
        onStatus: ((String) -> Void)? = nil,
        onStepsUpdate: (([AIOrchestratorStep]) -> Void)? = nil
    ) async throws -> AIOrchestratorResult {
        let store = AIConfigStore.shared
        let catalog = AIWorkerCatalog.build(from: store)
        let orchestratorRoute = routeOverride ?? store.resolvedRoute(for: .deep)
        let hasAttachment = attachment != nil

        onStatus?(L(
            "Оркестратор (\(orchestratorRoute.provider.shortName)) планирует подзадачи…",
            "Orchestrator (\(orchestratorRoute.provider.shortName)) planning subtasks…"
        ))

        let plannerInstruction = """
        You are the Orchestrator for Dots Companion. Your job is to decide whether the user's request benefits from delegating 2 to 5 independent subtasks to the most suitable connected models, OR whether it is trivial/single-step and should be answered directly.

        Available worker targets:
        \(catalog.promptTable())

        Rules:
        - Pick the BEST-FIT target for each subtask (use fast/cheap targets for translation, summaries, extraction, formatting; vision targets for images/PDF; deep/code targets for complex coding, math, or architecture).
        - Never split simple 1-step requests (like setting a timer, a greeting, or a 1-sentence factual question) — set "direct": true for those.
        - Output ONLY a compact JSON object (no markdown commentary outside JSON):
          {"direct": true}
          OR
          {"direct": false, "plan": "1-sentence plan", "subtasks": [{"role": "Short role", "target": "fast|vision|deep|provider:model", "instruction": "Clear self-contained task", "input": "Relevant text slice if any", "include_attachment": false}]}
        - Max 5 subtasks. Keep instructions crisp and self-contained.
        """

        let planResponse = try await AIBrainClient.shared.ask(
            prompt: prompt,
            role: .deep,
            routeOverride: orchestratorRoute,
            attachment: attachment,
            history: history,
            enableTools: false,
            delegate: nil,
            systemPromptExtra: plannerInstruction,
            onStatus: nil
        )

        let parsed = Self.parsePlan(from: planResponse.text)

        // If trivial or model chose direct handling, run normal single-pass with full tools
        guard let plan = parsed,
              plan.direct != true,
              let rawSubtasks = plan.subtasks,
              !rawSubtasks.isEmpty else {
            onStatus?(L(
                "\(orchestratorRoute.provider.shortName) отвечает напрямую…",
                "\(orchestratorRoute.provider.shortName) answering directly…"
            ))
            let directResp = try await AIBrainClient.shared.ask(
                prompt: prompt,
                role: .deep,
                routeOverride: orchestratorRoute,
                attachment: attachment,
                history: history,
                enableTools: enableTools,
                delegate: delegate,
                onStatus: onStatus
            )
            return AIOrchestratorResult(
                response: directResp,
                planSummary: LT("Задача решена напрямую без делегирования"),
                steps: [],
                orchestratorRoute: orchestratorRoute
            )
        }

        let bounded = Array(rawSubtasks.prefix(5))
        var steps: [AIOrchestratorStep] = bounded.enumerated().map { idx, st in
            let roleTitle = (st.role?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
                ?? L("Воркер \(idx + 1)", "Worker \(idx + 1)")
            let reqTarget = st.target ?? "fast"
            let needsVis = (st.include_attachment == true) && hasAttachment
            let resolved = catalog.resolve(target: reqTarget, needsVision: needsVis, customStore: store)
            return AIOrchestratorStep(
                id: UUID(),
                role: roleTitle,
                targetRequested: reqTarget,
                route: resolved,
                status: .running,
                output: "",
                durationMs: nil
            )
        }
        onStepsUpdate?(steps)

        let total = steps.count
        var doneCount = 0
        onStatus?(L(
            "Запущено воркеров: \(total) (0/\(total) готово)…",
            "Running \(total) workers (0/\(total) done)…"
        ))

        let workerJobs: [(Int, AIOrchestratorStep, String, AIFileAttachment?)] = bounded.enumerated().map { idx, st in
            let step = steps[idx]
            var workerPrompt = st.instruction?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if let inp = st.input?.trimmingCharacters(in: .whitespacesAndNewlines), !inp.isEmpty {
                workerPrompt += "\n\nINPUT:\n\(inp)"
            }
            if workerPrompt.isEmpty {
                workerPrompt = prompt
            }
            let att = (st.include_attachment == true) ? attachment : nil
            return (idx, step, workerPrompt, att)
        }

        await withTaskGroup(of: (Int, AIOrchestratorStepStatus, String, Int).self) { group in
            for (idx, step, workerPrompt, att) in workerJobs {
                group.addTask {
                    let t0 = ProcessInfo.processInfo.systemUptime
                    do {
                        let resp = try await AIBrainClient.shared.ask(
                            prompt: workerPrompt,
                            role: .quickAsk,
                            routeOverride: step.route,
                            attachment: att,
                            enableTools: false,
                            delegate: nil,
                            systemPromptExtra: "You are a focused specialist worker assigned the role '\(step.role)'. Return only the crisp, accurate result for your assigned subtask without filler.",
                            onStatus: nil
                        )
                        let ms = Int((ProcessInfo.processInfo.systemUptime - t0) * 1000)
                        return (idx, .done, resp.text, ms)
                    } catch {
                        let ms = Int((ProcessInfo.processInfo.systemUptime - t0) * 1000)
                        return (idx, .failed(error.localizedDescription), "", ms)
                    }
                }
            }

            for await (idx, status, output, ms) in group {
                guard idx < steps.count else { continue }
                steps[idx].status = status
                steps[idx].output = output
                steps[idx].durationMs = ms
                doneCount += 1
                onStepsUpdate?(steps)
                onStatus?(L(
                    "Воркеры: \(doneCount)/\(total) готово…",
                    "Workers: \(doneCount)/\(total) done…"
                ))
            }
        }

        onStatus?(L(
            "Оркестратор (\(orchestratorRoute.provider.shortName)) собирает итог…",
            "Orchestrator (\(orchestratorRoute.provider.shortName)) synthesizing final answer…"
        ))

        var workerBundle: [String] = []
        for (i, st) in steps.enumerated() {
            switch st.status {
            case .done:
                workerBundle.append("### Subtask \(i + 1): \(st.role) [\(st.routeShortLabel)]\n\(st.output)")
            case .failed(let err):
                workerBundle.append("### Subtask \(i + 1): \(st.role) [\(st.routeShortLabel)] — FAILED: \(err)")
            default:
                break
            }
        }

        let synthesisPrompt = """
        ORIGINAL USER REQUEST:
        \(prompt)

        WORKER RESULTS:
        \(workerBundle.joined(separator: "\n\n"))

        Synthesize a single, crisp, high-quality final answer for the user in their language. Verify and reconcile worker outputs (if any worker failed, fill the gap yourself). Use Dots Companion tools if the user asked for actions (timers, reminders, Pocket, etc.).
        """

        let finalResp = try await AIBrainClient.shared.ask(
            prompt: synthesisPrompt,
            role: .deep,
            routeOverride: orchestratorRoute,
            attachment: nil,
            history: history,
            enableTools: enableTools,
            delegate: delegate,
            onStatus: onStatus
        )

        return AIOrchestratorResult(
            response: finalResp,
            planSummary: plan.plan?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
            steps: steps,
            orchestratorRoute: orchestratorRoute
        )
    }

    static func parsePlan(from raw: String) -> AIOrchestratorPlanPayload? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        var candidate = trimmed
        if let start = trimmed.range(of: "```json"),
           let end = trimmed.range(of: "```", range: start.upperBound..<trimmed.endIndex) {
            candidate = String(trimmed[start.upperBound..<end.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        } else if let start = trimmed.range(of: "```"),
                  let end = trimmed.range(of: "```", range: start.upperBound..<trimmed.endIndex) {
            candidate = String(trimmed[start.upperBound..<end.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let braceStart = candidate.firstIndex(of: "{"),
           let braceEnd = candidate.lastIndex(of: "}") {
            candidate = String(candidate[braceStart...braceEnd])
        }
        guard let data = candidate.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(AIOrchestratorPlanPayload.self, from: data)
    }
}
