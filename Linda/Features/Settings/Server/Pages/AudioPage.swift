import Foundation

/// Admin › Settings › Audio: speech to text (`stt`), text to speech (`tts`) and voice calls (`realtime`).
/// Each engine's own settings show only while that engine is chosen; the others keep their saved values.
extension ConfigPage {
    static let audio: ConfigPage = {
        typealias F = ConfigField
        func stt(_ names: String...) -> (JSONValue) -> Bool {
            { names.contains($0.value(at: ["stt", "ENGINE"])?.string ?? "") }
        }
        func tts(_ names: String...) -> (JSONValue) -> Bool {
            { names.contains($0.value(at: ["tts", "ENGINE"])?.string ?? "") }
        }
        let calls = F.whenOn("realtime", "ENABLED")
        // A call signs in with a key unless Azure is set to Microsoft Entra ID.
        let callKey: (JSONValue) -> Bool = {
            calls($0) && !($0.value(at: ["realtime", "PROVIDER"])?.string == "azure"
                           && $0.value(at: ["realtime", "AUTH_TYPE"])?.string == "microsoft_entra_id")
        }
        return ConfigPage(endpoint: ServerConfigEndpoint(get: "/api/v1/audio/config", post: "/api/v1/audio/config/update"), sections: [
            ConfigSection("Speech to text", [
                // These five are the engines the server transcribes with. A value for transcribing in the browser
                // isn't one the server ever reads, so it isn't offered; a stored one stays chosen and choosable.
                F("stt", "ENGINE", title: "Engine", detail: "What turns recordings and dictation into text.",
                  kind: .choice([.init("", "Whisper on the server"), .init("openai", "OpenAI"), .init("deepgram", "Deepgram"),
                                 .init("azure", "Azure AI Speech"), .init("mistral", "Mistral")])),
                F("stt", "WHISPER_MODEL", title: "Whisper model", detail: "Saving downloads the model when the server doesn't have it yet.",
                  kind: .text(placeholder: "base"), empty: .string(""), when: stt("")),
                F("stt", "OPENAI_API_BASE_URL", title: "API URL", kind: .text(placeholder: "https://api.openai.com/v1"), empty: .string(""),
                  when: stt("openai")),
                F("stt", "OPENAI_API_KEY", title: "API key", kind: .secret, empty: .string(""), when: stt("openai")),
                F("stt", "OPENAI_API_REQUEST_FORMAT", title: "Request format",
                  detail: "How the recording is sent: as a file upload, or inside the JSON request.",
                  kind: .choice([.init("multipart", "File upload"), .init("json", "JSON")]), when: stt("openai")),
                F("stt", "DEEPGRAM_API_KEY", title: "API key", kind: .secret, empty: .string(""), when: stt("deepgram")),
                F("stt", "AZURE_API_KEY", title: "API key", kind: .secret, empty: .string(""), when: stt("azure")),
                F("stt", "AZURE_REGION", title: "Region", kind: .text(placeholder: "eastus"), empty: .string(""), when: stt("azure")),
                F("stt", "AZURE_BASE_URL", title: "Endpoint URL", detail: "Used instead of the region's own address.", kind: .text(),
                  empty: .string(""), when: stt("azure")),
                F("stt", "AZURE_LOCALES", title: "Languages", detail: "Locale codes separated by commas. Leave empty for a broad default set.",
                  kind: .text(placeholder: "en-US, de-DE"), empty: .string(""), when: stt("azure")),
                F("stt", "AZURE_MAX_SPEAKERS", title: "Speakers to tell apart", kind: .text(placeholder: "3"), empty: .string(""),
                  when: stt("azure")),
                F("stt", "MISTRAL_API_BASE_URL", title: "API URL", kind: .text(placeholder: "https://api.mistral.ai/v1"), empty: .string(""),
                  when: stt("mistral")),
                F("stt", "MISTRAL_API_KEY", title: "API key", kind: .secret, empty: .string(""), when: stt("mistral")),
                F("stt", "MISTRAL_USE_CHAT_COMPLETIONS", title: "Use chat completions",
                  detail: "Sends the recording to Mistral's chat endpoint instead of its transcription endpoint.", kind: .toggle,
                  when: stt("mistral")),
                F("stt", "MODEL", title: "Model", kind: .text(), empty: .string(""), when: stt("openai", "deepgram", "mistral")),
                F("stt", "SUPPORTED_CONTENT_TYPES", title: "Accepted audio types",
                  detail: "Media types people may upload for transcription, separated by commas. Leave empty for the server's default.",
                  kind: .list(placeholder: "audio/*, video/webm"), empty: .array([])),
                F("stt", "ALLOWED_EXTENSIONS", title: "Accepted file extensions",
                  detail: "Separated by commas. Leave empty to accept any extension.",
                  kind: .list(placeholder: "mp3, wav, m4a"), empty: .array([])),
            ]),
            ConfigSection("Text to speech", [
                // With no engine the server makes no speech at all: reading aloud is left to whatever shows the chat.
                F("tts", "ENGINE", title: "Engine", detail: "What reads replies aloud.",
                  kind: .choice([.init("", "The app or browser"), .init("transformers", "Transformers on the server"), .init("openai", "OpenAI"),
                                 .init("openai-realtime", "OpenAI Realtime"), .init("elevenlabs", "ElevenLabs"),
                                 .init("azure", "Azure AI Speech"), .init("mistral", "Mistral")])),
                F("tts", "OPENAI_API_BASE_URL", title: "API URL", kind: .text(placeholder: "https://api.openai.com/v1"), empty: .string(""),
                  when: tts("openai", "openai-realtime")),
                F("tts", "OPENAI_API_KEY", title: "API key", kind: .secret, empty: .string(""), when: tts("openai", "openai-realtime")),
                F("tts", "API_KEY", title: "API key", kind: .secret, empty: .string(""), when: tts("elevenlabs", "azure")),
                F("tts", "AZURE_SPEECH_REGION", title: "Region", kind: .text(placeholder: "eastus"), empty: .string(""), when: tts("azure")),
                F("tts", "AZURE_SPEECH_BASE_URL", title: "Endpoint URL", detail: "Used instead of the region's own address.", kind: .text(),
                  empty: .string(""), when: tts("azure")),
                F("tts", "AZURE_SPEECH_OUTPUT_FORMAT", title: "Output format", kind: .text(placeholder: "audio-24khz-160kbitrate-mono-mp3"),
                  empty: .string(""), when: tts("azure")),
                F("tts", "MISTRAL_API_BASE_URL", title: "API URL", kind: .text(placeholder: "https://api.mistral.ai/v1"), empty: .string(""),
                  when: tts("mistral")),
                F("tts", "MISTRAL_API_KEY", title: "API key", kind: .secret, empty: .string(""), when: tts("mistral")),
                F("tts", "MODEL", title: "Model", kind: .text(), empty: .string(""),
                  when: tts("transformers", "openai", "openai-realtime", "elevenlabs", "mistral")),
                F("tts", "VOICE", title: "Voice", detail: "Used unless a person picks their own.", kind: .text(), empty: .string("")),
                // The server keeps this word and hands it to its apps without reading it, and nothing in it lists
                // the words they know. So it is typed as it is stored, not picked from a list Linda made up.
                F("tts", "SPLIT_ON", title: "Speak in pieces",
                  detail: "The word the server's apps go by when cutting a reply into pieces to speak one after another. The server starts with punctuation.",
                  kind: .text(placeholder: "punctuation"), empty: .string("")),
                F("tts", "OPENAI_PARAMS", title: "Extra request fields", detail: "JSON added to every speech request.", kind: .json,
                  when: tts("openai")),
                F("tts", "REALTIME_TTS_PROMPT_TEMPLATE", title: "Speaking instructions",
                  detail: "Tells the model how to read a reply aloud. Leave empty for Open WebUI's default.", kind: .multiline(),
                  when: tts("openai-realtime")),
            ]),
            ConfigSection("Voice calls", [
                F("realtime", "ENABLED", title: "Realtime calls",
                  detail: "People talk with a speech model directly instead of having their words transcribed and the reply read aloud.",
                  kind: .toggle),
                F("realtime", "PROVIDER", title: "Provider", kind: .choice([.init("openai", "OpenAI"), .init("azure", "Azure OpenAI")]),
                  when: calls),
                F("realtime", "AUTH_TYPE", title: "Sign-in",
                  kind: .choice([.init("api_key", "API key"), .init("microsoft_entra_id", "Microsoft Entra ID")]),
                  when: { calls($0) && F.whenValue("realtime", "PROVIDER", is: "azure")($0) }),
                F("realtime", "OPENAI_API_BASE_URL", title: "API URL", kind: .text(placeholder: "https://api.openai.com/v1"),
                  empty: .string(""), when: calls),
                F("realtime", "OPENAI_API_KEY", title: "API key", kind: .secret, empty: .string(""), when: callKey),
                F("realtime", "MODEL", title: "Model", kind: .text(placeholder: "gpt-realtime-2.1-mini"), empty: .string(""), when: calls).keepingWhenEmptied(),
                F("realtime", "VOICE", title: "Voice", kind: .text(placeholder: "marin"), empty: .string(""), when: calls).keepingWhenEmptied(),
                F("realtime", "TRANSCRIPTION_MODEL", title: "Transcription model", detail: "Writes down what the person says during a call.",
                  kind: .text(placeholder: "gpt-transcribe"), empty: .string(""), when: calls).keepingWhenEmptied(),
                F("realtime", "INPUT_PARAMS", title: "Microphone options",
                  detail: "JSON added to the call's audio input settings, such as turn detection.", kind: .json, when: calls),
                F("realtime", "REALTIME_CALL_PROMPT_TEMPLATE", title: "Call instructions",
                  detail: "Tells the model how to behave in a call. Leave empty for Open WebUI's default.", kind: .multiline(), when: calls),
            ]),
        ], note: "With the server's own Whisper for dictation, saving reloads that model, which can take a while.")
    }()
}
