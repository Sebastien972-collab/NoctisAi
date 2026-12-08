// Created by Sébastien DAGUIN

import MLXLMCommon
import MLXVLM
#if os(macOS)
import MLXLLM
#endif

enum MLXModelProfile: Equatable, Sendable {
    case bonsai
    case gptOSS
    case standard

    static let gptOSSModelID = "mlx-community/gpt-oss-20b-MXFP4-Q8"

    static func resolve(model: ModelContainer) async -> Self {
        await model.perform { context in
            #if os(macOS)
            if context.model is GPTOSSModel { return .gptOSS }
            #endif
            return context.model is PrismHadamardQwen35 ? .bonsai : .standard
        }
    }

    var maximumOutputTokens: Int { self == .gptOSS ? 4_096 : 2_048 }

    /// Reserve enough of the model window for the largest selectable output.
    var maximumReservedOutputTokens: Int { maximumOutputTokens(for: .deep) }

    func maximumOutputTokens(for effort: ReasoningEffort) -> Int {
        switch (self, effort) {
        case (.gptOSS, .balanced): 6_144
        case (.gptOSS, .deep): 8_192
        case (.bonsai, .balanced): 8_192
        case (.bonsai, .deep): 12_288
        default: maximumOutputTokens
        }
    }

    var generationParameters: GenerateParameters {
        switch self {
        case .bonsai:
            BonsaiModelConfiguration.generationParameters
        case .gptOSS:
            // Leave room for analysis and a final answer, with a bounded cache on 18 GB Macs.
            GenerateParameters(
                maxTokens: maximumOutputTokens,
                maxKVSize: 12_288,
                temperature: 1,
                topP: 1,
                prefill: .init(stepSize: 256),
                toolCallPolicy: .init(recovery: .disabled, validation: .strict)
            )
        case .standard:
            GenerateParameters(maxTokens: maximumOutputTokens)
        }
    }

    var additionalContext: [String: any Sendable]? {
        switch self {
        case .bonsai: BonsaiModelConfiguration.additionalContext
        case .gptOSS: ["reasoning_effort": "low"]
        case .standard: nil
        }
    }

    func generationParameters(for effort: ReasoningEffort) -> GenerateParameters {
        var parameters = generationParameters
        parameters.maxTokens = maximumOutputTokens(for: effort)
        if self == .gptOSS, effort == .deep {
            // Keep the entire bounded input and deep output in full-attention layers.
            parameters.maxKVSize = 16_384
        }
        if self == .bonsai, effort == .balanced || effort == .deep {
            // Prism's thinking sampler differs from its non-thinking preset.
            parameters.temperature = 1
            parameters.topP = 0.95
            parameters.presencePenalty = 1
            parameters.maxKVSize = 20_480
        }
        return parameters
    }

    func additionalContext(for effort: ReasoningEffort) -> [String: any Sendable]? {
        switch self {
        case .gptOSS:
            let level = switch effort {
            case .deep: "high"
            case .balanced: "medium"
            case .automatic, .fast: "low"
            }
            return ["reasoning_effort": level]
        case .bonsai:
            return ["enable_thinking": effort == .balanced || effort == .deep]
        case .standard:
            return additionalContext
        }
    }
}

enum MLXWebGenerationPhase: Sendable {
    case ordinary, research, synthesis

    // This allocation is independent of every research call. The final pass cannot call tools,
    // uses the fast/non-thinking preset, and has its own output allowance in the model window.
    static let synthesisTokens = 1_024

    func parameters(profile: MLXModelProfile, effort: ReasoningEffort) -> GenerateParameters {
        var parameters = profile.generationParameters(for: self == .synthesis ? .fast : effort)
        switch self {
        case .ordinary: break
        case .research: parameters.maxTokens = profile.maximumOutputTokens(for: effort) - Self.synthesisTokens
        case .synthesis: parameters.maxTokens = Self.synthesisTokens
        }
        return parameters
    }
}
