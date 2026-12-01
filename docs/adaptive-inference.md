# Validate adaptive inference

This feature keeps GPT-OSS on Mac and Bonsai on iOS. It changes the generation
configuration for a user turn, not the model files or their lifetime. The `fast`
profile preserves the previous low/off settings; speedups relative to those settings
must be measured rather than assumed.

## Functional checks

Run the package tests without downloading weights, then validate the paired Fullmoon
branch on Mac and an iPhone. Use the same Noctis revision as the app's package lock.

1. Select Fast, Balanced and Deep for three independent conversations. Confirm the
   selected setting reaches the engine, and changing it causes no model download or
   model load phase.
2. Select Auto. A simple greeting should resolve to Fast. Compare a comparison request
   and an explicitly complex analysis against manual selection. Auto is a local
   heuristic; it does not inspect a model's hidden reasoning or call a classifier.
3. Perform a Web request that requires a tool and a continuation. The effort resolved
   from the original user request must stay constant after every tool result and
   context-reduction retry.
4. Cancel before the first text and during a tool call. Start another turn with a
   different effort. Confirm cleanup completes, the generation lease is released,
   and the previous mode does not leak into the new request.
5. In Fullmoon, interrupt a reply, change the selected mode and retry that reply.
   The retry must retain its original request settings. A new message uses the new
   selection. Confirm the saved activity still decodes after closing and reopening.
6. Exercise a generation limit. A response that exhausts its budget must be marked
   incomplete; a thinking-only result must not be reported as a successful answer.
7. Check the composer on iPhone, iPad and Mac with long localized labels, Dynamic
   Type, light/dark appearance, dictation and an active generation.

For CLI parsing, cover options before/after a subcommand, all four modes, invalid or
missing values, duplicate options and a literal prompt protected with `--`.
Help, mode inspection and invalid commands must not load a model.

## Measure latency on the target device

Use a Release build, the same model revision, power conditions, and input text. Record
the app/CLI revision, device, OS, context size and selected/resolved effort. Do not mix
model loading with generation latency:

- **Cold process:** a newly launched process with model files already cached.
- **Warm model, fresh conversation:** the same loaded service, reset conversation.
- **Conversation continuation:** the same service with an explicitly recorded history.

Warm the process before the warm-model series. Start each independent mode comparison
from an equivalent conversation state and alternate the order of the modes. Run at
least five samples per condition. Report the median and range, retaining slow or
failed samples rather than discarding them.

Measure the load duration, time to first generated token where available, time to
first visible answer text, total generation time, output length, and peak process
memory. Also observe system memory pressure and swap on the 18 GB Mac. GPT-OSS analysis
is internal, so first visible text is not the first generated token.

Use offline questions first. Measure tool-enabled requests separately because network
latency and tool availability can dominate the result. A successful build or a mock
test is not a speed benchmark or a live Web qualification.

## Expected tradeoffs

GPT-OSS supports low, medium and high reasoning. Bonsai supports thinking on/off;
Balanced and Deep differ in their output allowance, not in a native three-level
control. The allowance includes both reasoning and final answer tokens. Higher
allowances may increase latency and memory use; they do not guarantee better answers.

The initial limits are 4,096/6,144/8,192 output tokens for GPT-OSS and
2,048/8,192/12,288 for Bonsai. Bonsai's thinking sampler follows its publisher's
recommendations, including an allowance of at least 8,192 tokens. Input remains
bounded, and configured output reserves are checked against the model context window.
GPT-OSS Deep uses a 16,384-token KV limit; Fast and Balanced keep 12,288. This prevents
the maximum input plus Deep output from exceeding the full-attention cache during a
single generation. Bonsai thinking caps its KV cache at 20,480 tokens. These caps
must be included in the device memory measurements.

Changing reasoning can change the rendered prompt and require prefill again, even
though the loaded weights are retained. The feature does not introduce a background
daemon, persistent GPU-state serialization, speculative decoding, or remote inference.

Primary references:

- [GPT-OSS model card](https://huggingface.co/openai/gpt-oss-20b)
- [Bonsai MLX model card](https://huggingface.co/prism-ml/Ternary-Bonsai-2-4B-mlx-2bit)
- [Pinned MLX Swift LM ChatSession](https://github.com/ml-explore/mlx-swift-lm/blob/3.33.0/Libraries/MLXLMCommon/ChatSession.swift)
