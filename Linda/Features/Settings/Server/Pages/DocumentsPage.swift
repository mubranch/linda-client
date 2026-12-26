import Foundation

/// Admin › Settings › Documents: the retrieval group without its `web` part (Web Search has that). Each
/// extraction engine's own settings show only while that engine is chosen; the others keep their saved values.
///
/// The server writes only the values that aren't null, so an emptied number keeps its saved value. The file
/// limits are the exception: they take "" for "no limit".
extension ConfigPage {
    static let documents: ConfigPage = {
        typealias F = ConfigField
        func engine(_ names: String...) -> (JSONValue) -> Bool {
            { names.contains($0.value(at: ["CONTENT_EXTRACTION_ENGINE"])?.string ?? "") }
        }
        func reranker(_ names: String...) -> (JSONValue) -> Bool {
            { names.contains($0.value(at: ["RAG_RERANKING_ENGINE"])?.string ?? "") }
        }
        let hybrid = F.whenOn("ENABLE_RAG_HYBRID_SEARCH")
        /// Embedding and retrieval are in use: files aren't handed to the model whole.
        let retrieving: (JSONValue) -> Bool = { $0.value(at: ["BYPASS_EMBEDDING_AND_RETRIEVAL"])?.bool != true }
        let hybridOn: (JSONValue) -> Bool = { retrieving($0) && hybrid($0) }

        return ConfigPage(endpoint: ServerConfigEndpoint(get: "/api/v1/retrieval/config", post: "/api/v1/retrieval/config/update"), sections: [
            ConfigSection("Reading files", [
                F("CONTENT_EXTRACTION_ENGINE", title: "Extraction engine", detail: "What turns an uploaded file into text.",
                  kind: .choice([.init("", "Built-in"), .init("external", "External"), .init("tika", "Tika"), .init("docling", "Docling"),
                                 .init("datalab_marker", "Datalab Marker"), .init("document_intelligence", "Document Intelligence"),
                                 .init("mistral_ocr", "Mistral OCR"), .init("paddleocr_vl", "PaddleOCR"), .init("mineru", "MinerU")])),
                F("CONTENT_EXTRACTION_SUPPORTED_MEDIA_MIME_TYPES", title: "Media types to extract",
                  detail: "Audio, video and image types the engine reads, separated by commas. Once set, an empty list means none.",
                  kind: .list(placeholder: "image/*, audio/mpeg"), empty: .array([]), when: { !engine("")($0) }),
                // Tika is handed this setting too.
                F("PDF_EXTRACT_IMAGES", title: "Read text in PDF images", detail: "Runs OCR on the pictures inside a PDF.", kind: .toggle,
                  when: engine("", "tika")),
                F("PDF_LOADER_MODE", title: "PDF loading",
                  kind: .choice([.init("page", "Page by page"), .init("single", "Whole document")]), when: engine("")),
            ]),
            ConfigSection("Engine", when: { !engine("")($0) }, [
                F("EXTERNAL_DOCUMENT_LOADER_URL", title: "Loader URL", kind: .text(), when: engine("external")),
                F("EXTERNAL_DOCUMENT_LOADER_API_KEY", title: "Loader API key", kind: .secret, when: engine("external")),
                F("EXTERNAL_DOCUMENT_LOADER_HEADERS", title: "Loader headers", detail: "Extra HTTP headers sent to the loader, as a JSON object.",
                  kind: .json, empty: .object([:]), when: engine("external")),

                F("TIKA_SERVER_URL", title: "Tika server URL", kind: .text(placeholder: "http://tika:9998"), when: engine("tika")),
                F("TIKA_SERVER_VERSION", title: "Tika version", detail: "The major version of the Tika server.", kind: .text(placeholder: "3"),
                  when: engine("tika")),

                F("DOCLING_SERVER_URL", title: "Docling server URL", kind: .text(placeholder: "http://docling:5001"), when: engine("docling")),
                F("DOCLING_API_KEY", title: "Docling API key", kind: .secret, when: engine("docling")),
                F("DOCLING_API_TIMEOUT", title: "Docling timeout", detail: "Seconds to wait for a file.", kind: .integer(), when: engine("docling")),
                F("DOCLING_PARAMS", title: "Docling options", detail: "Options passed to Docling, as a JSON object.", kind: .json,
                  empty: .object([:]), when: engine("docling")),

                F("DATALAB_MARKER_API_KEY", title: "Datalab API key", kind: .secret, when: engine("datalab_marker")),
                F("DATALAB_MARKER_API_BASE_URL", title: "Datalab API URL", kind: .text(placeholder: "Default"), when: engine("datalab_marker")),
                F("DATALAB_MARKER_OUTPUT_FORMAT", title: "Output format",
                  kind: .choice([.init("markdown", "Markdown"), .init("json", "JSON"), .init("html", "HTML")]), when: engine("datalab_marker")),
                F("DATALAB_MARKER_USE_LLM", title: "Use a language model", detail: "Slower, and better with tables and forms.", kind: .toggle,
                  when: engine("datalab_marker")),
                F("DATALAB_MARKER_FORCE_OCR", title: "Always run OCR", detail: "Also on pages that already have text.", kind: .toggle,
                  when: engine("datalab_marker")),
                F("DATALAB_MARKER_STRIP_EXISTING_OCR", title: "Replace existing OCR text", kind: .toggle, when: engine("datalab_marker")),
                F("DATALAB_MARKER_FORMAT_LINES", title: "Format lines", detail: "Keeps inline math and styling in each line.", kind: .toggle,
                  when: engine("datalab_marker")),
                F("DATALAB_MARKER_PAGINATE", title: "Mark page breaks", kind: .toggle, when: engine("datalab_marker")),
                F("DATALAB_MARKER_DISABLE_IMAGE_EXTRACTION", title: "Leave out images", kind: .toggle, when: engine("datalab_marker")),
                F("DATALAB_MARKER_SKIP_CACHE", title: "Skip Datalab's cache", detail: "Converts the file again even if Datalab has seen it.",
                  kind: .toggle, when: engine("datalab_marker")),
                F("DATALAB_MARKER_ADDITIONAL_CONFIG", title: "More Datalab options", detail: "JSON text passed to Datalab.", kind: .multiline(),
                  when: engine("datalab_marker")),

                F("DOCUMENT_INTELLIGENCE_ENDPOINT", title: "Document Intelligence endpoint", kind: .text(), when: engine("document_intelligence")),
                F("DOCUMENT_INTELLIGENCE_KEY", title: "Document Intelligence key", kind: .secret, when: engine("document_intelligence")),
                F("DOCUMENT_INTELLIGENCE_MODEL", title: "Document Intelligence model", kind: .text(placeholder: "prebuilt-layout"),
                  when: engine("document_intelligence")),

                F("MISTRAL_OCR_API_BASE_URL", title: "Mistral API URL", kind: .text(placeholder: "https://api.mistral.ai/v1"), when: engine("mistral_ocr")),
                F("MISTRAL_OCR_API_KEY", title: "Mistral API key", kind: .secret, when: engine("mistral_ocr")),
                F("MISTRAL_OCR_USE_BASE64", title: "Send files inline", detail: "Sends the file in the request instead of uploading it first.",
                  kind: .toggle, when: engine("mistral_ocr")),
                F("MISTRAL_OCR_PARAMS", title: "Mistral OCR options", detail: "Options passed to Mistral, as a JSON object.", kind: .json,
                  empty: .object([:]), when: engine("mistral_ocr")),

                F("PADDLEOCR_VL_BASE_URL", title: "PaddleOCR URL", kind: .text(placeholder: "http://localhost:8080"), when: engine("paddleocr_vl")),
                F("PADDLEOCR_VL_TOKEN", title: "PaddleOCR token", kind: .secret, when: engine("paddleocr_vl")),

                F("MINERU_API_MODE", title: "MinerU service", kind: .choice([.init("local", "Your own server"), .init("cloud", "MinerU cloud")]),
                  when: engine("mineru")),
                F("MINERU_API_URL", title: "MinerU URL", kind: .text(placeholder: "http://localhost:8000"), when: engine("mineru")),
                F("MINERU_API_KEY", title: "MinerU API key", kind: .secret, when: engine("mineru")),
                F("MINERU_API_TIMEOUT", title: "MinerU timeout", detail: "Seconds to wait for a file.", kind: .integer(), when: engine("mineru")),
                F("MINERU_FILE_EXTENSIONS", title: "File types for MinerU", detail: "Other files are read by the built-in engine.",
                  kind: .list(placeholder: "pdf"), empty: .array([]), when: engine("mineru")),
                F("MINERU_PARAMS", title: "MinerU options", detail: "Options passed to MinerU, as a JSON object.", kind: .json,
                  empty: .object([:]), when: engine("mineru")),
            ]),
            ConfigSection("Retrieval", [
                F("BYPASS_EMBEDDING_AND_RETRIEVAL", title: "Give files whole",
                  detail: "Skips embedding and retrieval: the model gets each attached file's full text.", kind: .toggle),
                F("RAG_FULL_CONTEXT", title: "Give found files whole",
                  detail: "When a search finds a file, the model gets all of it instead of the matching pieces.", kind: .toggle, when: retrieving),
                F("RAG_FULL_TEXT_THRESHOLD", title: "Short file length",
                  detail: "A file whose text is no longer than this is given to the model whole. 0 turns this off.", kind: .integer()),
                // The server counts tokens only for "token"; any other value, the empty default too, counts characters.
                F("RAG_FULL_TEXT_THRESHOLD_TYPE", title: "Short file length counts", detail: "What the length above is measured in.",
                  kind: .choice([.init("", "Characters"), .init("token", "Tokens")])),
                F("TOP_K", title: "Pieces per search", detail: "How many pieces of text a search hands to the model.", kind: .integer(),
                  when: retrieving),
                F("RAG_TEMPLATE", title: "Retrieval prompt", detail: "How found text is put in front of the model. Empty uses the server's own.",
                  kind: .multiline(placeholder: "The server's default prompt")),
            ]),
            ConfigSection("Splitting text", when: retrieving, [
                F("TEXT_SPLITTER", title: "Split by",
                  kind: .choice([.init("", "Characters"), .init("token", "Tokens (tiktoken)"), .init("token_transformers", "Tokens (Transformers)")])),
                F("RAG_TOKENIZER_MODEL", title: "Tokenizer model", detail: "The Hugging Face model whose tokenizer counts the tokens.",
                  kind: .text(), when: F.whenValue("TEXT_SPLITTER", is: "token_transformers")),
                F("ENABLE_MARKDOWN_HEADER_TEXT_SPLITTER", title: "Split at Markdown headings", detail: "Pieces start at a document's headings.",
                  kind: .toggle),
                F("CHUNK_SIZE", title: "Piece size", kind: .integer()),
                F("CHUNK_OVERLAP", title: "Piece overlap", detail: "How much of a piece is repeated at the start of the next.", kind: .integer()),
                F("CHUNK_MIN_SIZE_TARGET", title: "Smallest piece", detail: "Smaller pieces are joined to their neighbor. 0 turns this off.",
                  kind: .integer()),
            ]),
            ConfigSection("Hybrid search", when: retrieving, [
                F("ENABLE_RAG_HYBRID_SEARCH", title: "Hybrid search",
                  detail: "Searches by keyword as well as by meaning, then reranks. The server turns this off again if the reranking model can't be loaded.",
                  kind: .toggle),
                F("ENABLE_RAG_HYBRID_SEARCH_ENRICHED_TEXTS", title: "Search file names too",
                  detail: "Adds each piece's file name, title, headings and source to what the keyword search reads.", kind: .toggle,
                  when: hybridOn),
                F("HYBRID_BM25_WEIGHT", title: "Keyword weight", detail: "From 0, meaning only, to 1, keywords only.", kind: .decimal(),
                  when: hybridOn),
                F("TOP_K_RERANKER", title: "Pieces to rerank", kind: .integer(), when: hybridOn),
                F("RELEVANCE_THRESHOLD", title: "Lowest relevance", detail: "Pieces scoring below this are left out. 0 keeps all.",
                  kind: .decimal(), when: hybridOn),
                F("RAG_RERANKING_ENGINE", title: "Reranking engine",
                  kind: .choice([.init("", "On the server"), .init("external", "External"), .init("decisions", "Decisions")]), when: hybridOn),
                F("RAG_RERANKING_MODEL", title: "Reranking model",
                  detail: "On the server, a Hugging Face model that is downloaded when you save. Empty scores by similarity alone.",
                  kind: .text(), when: hybridOn),
                F("RAG_RERANKING_BATCH_SIZE", title: "Reranking batch size", kind: .integer(), when: { hybridOn($0) && reranker("")($0) }),
                F("RAG_EXTERNAL_RERANKER_URL", title: "Reranker URL", kind: .text(),
                  when: { hybridOn($0) && reranker("external", "decisions")($0) }),
                F("RAG_EXTERNAL_RERANKER_API_KEY", title: "Reranker API key", kind: .secret,
                  when: { hybridOn($0) && reranker("external", "decisions")($0) }),
                F("RAG_EXTERNAL_RERANKER_TIMEOUT", title: "Reranker timeout", detail: "Seconds to wait for an answer.",
                  kind: .text(placeholder: "Default"), when: { hybridOn($0) && reranker("external", "decisions")($0) }),
            ]),
            ConfigSection("File limits", [
                F("FILE_MAX_SIZE", title: "Largest file", detail: "Megabytes.", kind: .integer(placeholder: "No limit"), empty: .string("")),
                F("FILE_MAX_COUNT", title: "Files per message", kind: .integer(placeholder: "No limit"), empty: .string("")),
                F("KNOWLEDGE_MAX_UPLOAD_COUNT", title: "Knowledge files per upload", kind: .integer(placeholder: "No limit"), empty: .string("")),
                F("KNOWLEDGE_MAX_FILE_COUNT", title: "Files per knowledge base", kind: .integer(placeholder: "No limit"), empty: .string("")),
                F("KNOWLEDGE_MAX_FILE_SIZE", title: "Largest knowledge file", detail: "Megabytes.", kind: .integer(placeholder: "No limit"), empty: .string("")),
                F("FILE_IMAGE_COMPRESSION_WIDTH", title: "Shrink images to width", detail: "Pixels. Uploaded images wider than this are made smaller.",
                  kind: .integer(placeholder: "Off"), empty: .string("")),
                F("FILE_IMAGE_COMPRESSION_HEIGHT", title: "Shrink images to height", detail: "Pixels.", kind: .integer(placeholder: "Off"),
                  empty: .string("")),
                F("ALLOWED_FILE_EXTENSIONS", title: "Allowed file types", detail: "File extensions separated by commas. Empty allows all.",
                  kind: .list(placeholder: "pdf, docx, txt"), empty: .array([])),
            ]),
            ConfigSection("Cloud drives", [
                F("ENABLE_GOOGLE_DRIVE_INTEGRATION", title: "Google Drive", detail: "People can attach files from Google Drive.", kind: .toggle),
                F("ENABLE_ONEDRIVE_INTEGRATION", title: "OneDrive", detail: "People can attach files from OneDrive.", kind: .toggle),
            ]),
        ], note: "Saving reloads the server's reranking model, as Open WebUI's own page does. If a model on the server fails to load, the server turns hybrid search off.")
    }()

    /// Admin › Settings › Documents › Embedding: its own group. The answer has the form's shape, so it goes
    /// back whole. The server saves a provider's URL and key only for the chosen engine, and loads the model
    /// again on every save.
    static let embedding: ConfigPage = {
        typealias F = ConfigField
        func engine(_ names: String...) -> (JSONValue) -> Bool {
            { names.contains($0.value(at: ["RAG_EMBEDDING_ENGINE"])?.string ?? "") }
        }
        let remote: (JSONValue) -> Bool = { !engine("")($0) }
        let reindex = "Changing this makes the files already indexed unfindable until every knowledge base is indexed again."

        return ConfigPage(endpoint: ServerConfigEndpoint(get: "/api/v1/retrieval/embedding", post: "/api/v1/retrieval/embedding/update"), sections: [
            ConfigSection("Embedding", [
                F("RAG_EMBEDDING_ENGINE", title: "Embedding engine", detail: "What turns text into vectors for search. " + reindex,
                  kind: .choice([.init("", "On the server"), .init("ollama", "Ollama"), .init("openai", "OpenAI"),
                                 .init("azure_openai", "Azure OpenAI")]),
                  empty: .string("")),
                F("RAG_EMBEDDING_MODEL", title: "Embedding model",
                  detail: reindex + " On the server, it is a Hugging Face model that is downloaded when you save.",
                  kind: .text(placeholder: "sentence-transformers/all-MiniLM-L6-v2"), empty: .string("")).keepingWhenEmptied(),
                F("openai_config", "url", title: "OpenAI API URL", kind: .text(placeholder: "https://api.openai.com/v1"), empty: .string(""),
                  when: engine("openai")),
                F("openai_config", "key", title: "OpenAI API key", kind: .secret, empty: .string(""), when: engine("openai")),
                F("ollama_config", "url", title: "Ollama URL", kind: .text(placeholder: "http://localhost:11434"), empty: .string(""),
                  when: engine("ollama")),
                F("ollama_config", "key", title: "Ollama API key", kind: .secret, empty: .string(""), when: engine("ollama")),
                F("azure_openai_config", "url", title: "Azure OpenAI URL", kind: .text(), empty: .string(""), when: engine("azure_openai")),
                F("azure_openai_config", "key", title: "Azure OpenAI key", kind: .secret, empty: .string(""), when: engine("azure_openai")),
                F("azure_openai_config", "version", title: "Azure API version", kind: .text(), empty: .string(""), when: engine("azure_openai")),
            ]),
            ConfigSection("Sending text", [
                F("RAG_EMBEDDING_BATCH_SIZE", title: "Batch size", detail: "Pieces of text embedded in one request.", kind: .integer(),
                  empty: .number(1)),
                F("ENABLE_ASYNC_EMBEDDING", title: "Send batches at once", detail: "Batches go out side by side instead of one after another.",
                  kind: .toggle, when: remote),
                F("RAG_EMBEDDING_CONCURRENT_REQUESTS", title: "Requests at once", detail: "0 is no limit.", kind: .integer(), empty: .number(0),
                  when: { remote($0) && F.whenOn("ENABLE_ASYNC_EMBEDDING")($0) }),
                F("RAG_EMBEDDING_QUERY_PREFIX", title: "Question prefix", detail: "Put before a search's text, for models that expect one.",
                  kind: .text(placeholder: "None")),
                F("RAG_EMBEDDING_CONTENT_PREFIX", title: "Content prefix", detail: "Put before a file's text, for models that expect one.",
                  kind: .text(placeholder: "None")),
            ]),
        ], note: "Saving reloads the embedding model on the server, which can take a while and downloads a new model.")
    }()
}
