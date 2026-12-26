import Foundation

/// Admin › Settings › Code Execution: running the code blocks of a reply, and the code interpreter a model
/// uses by itself. Jupyter's settings show only while Jupyter is the engine.
extension ConfigPage {
    static let codeExecution: ConfigPage = {
        typealias F = ConfigField
        let engines: [F.Choice] = [.init("pyodide", "Pyodide (in the browser)"), .init("jupyter", "Jupyter")]
        let auths: [F.Choice] = [.init("", "None"), .init("token", "Token"), .init("password", "Password")]

        let running = F.whenOn("ENABLE_CODE_EXECUTION")
        let runningJupyter: (JSONValue) -> Bool = { running($0) && F.whenValue("CODE_EXECUTION_ENGINE", is: "jupyter")($0) }
        let interpreting = F.whenOn("ENABLE_CODE_INTERPRETER")
        let interpretingJupyter: (JSONValue) -> Bool = { interpreting($0) && F.whenValue("CODE_INTERPRETER_ENGINE", is: "jupyter")($0) }

        return ConfigPage(endpoint: ServerConfigEndpoint("/api/v1/configs/code_execution"), sections: [
            ConfigSection("Running code", [
                F("ENABLE_CODE_EXECUTION", title: "Run code blocks", detail: "People can run the code in a reply.", kind: .toggle),
                F("CODE_EXECUTION_ENGINE", title: "Engine", detail: "The server itself runs code only with Jupyter.", kind: .choice(engines),
                  empty: .string(""), when: running),
                F("CODE_EXECUTION_JUPYTER_URL", title: "Jupyter URL", kind: .text(placeholder: "http://jupyter:8888"), when: runningJupyter),
                F("CODE_EXECUTION_JUPYTER_AUTH", title: "Jupyter sign-in", kind: .choice(auths), when: runningJupyter),
                F("CODE_EXECUTION_JUPYTER_AUTH_TOKEN", title: "Jupyter token", kind: .secret,
                  when: { runningJupyter($0) && F.whenValue("CODE_EXECUTION_JUPYTER_AUTH", is: "token")($0) }),
                F("CODE_EXECUTION_JUPYTER_AUTH_PASSWORD", title: "Jupyter password", kind: .secret,
                  when: { runningJupyter($0) && F.whenValue("CODE_EXECUTION_JUPYTER_AUTH", is: "password")($0) }),
                F("CODE_EXECUTION_JUPYTER_TIMEOUT", title: "Time limit", detail: "Seconds a run may take.", kind: .integer(placeholder: "60"),
                  when: runningJupyter),
            ]),
            ConfigSection("Code interpreter", [
                F("ENABLE_CODE_INTERPRETER", title: "Code interpreter", detail: "Models can write and run code to answer.", kind: .toggle),
                F("CODE_INTERPRETER_ENGINE", title: "Engine", kind: .choice(engines), empty: .string(""), when: interpreting),
                F("CODE_INTERPRETER_JUPYTER_URL", title: "Jupyter URL", kind: .text(placeholder: "http://jupyter:8888"), when: interpretingJupyter),
                F("CODE_INTERPRETER_JUPYTER_AUTH", title: "Jupyter sign-in", kind: .choice(auths), when: interpretingJupyter),
                F("CODE_INTERPRETER_JUPYTER_AUTH_TOKEN", title: "Jupyter token", kind: .secret,
                  when: { interpretingJupyter($0) && F.whenValue("CODE_INTERPRETER_JUPYTER_AUTH", is: "token")($0) }),
                F("CODE_INTERPRETER_JUPYTER_AUTH_PASSWORD", title: "Jupyter password", kind: .secret,
                  when: { interpretingJupyter($0) && F.whenValue("CODE_INTERPRETER_JUPYTER_AUTH", is: "password")($0) }),
                F("CODE_INTERPRETER_JUPYTER_TIMEOUT", title: "Time limit", detail: "Seconds a run may take.", kind: .integer(placeholder: "60"),
                  when: interpretingJupyter),
                F("CODE_INTERPRETER_PROMPT_TEMPLATE", title: "Interpreter prompt",
                  detail: "What tells the model how to use the interpreter. Empty uses the server's own.",
                  kind: .multiline(placeholder: "The server's default prompt"), when: interpreting),
            ]),
        ])
    }()
}
