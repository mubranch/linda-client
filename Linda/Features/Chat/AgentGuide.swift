import Foundation

/// What Linda tells the model, with every turn: how to lay out a reply, and about Open WebUI's agent tools (how to
/// hand work to sub-agents so that their reports come back once and in order, and what the machine's tools answer).
/// It is part of the chat's system text, so it works on any Open WebUI server, with nothing installed or changed there.
nonisolated enum AgentGuide {
    /// For a chat whose server has sub-agents on (the model has `delegate_task`).
    ///
    /// A sub-agent the reply waits for (`background: false`) is the server's dependable mode: over the limit of
    /// running sub-agents it waits its turn, its report is the call's result (once), and so is its error. One
    /// sent to the background is refused over the limit, reports in a message that starts another reply even
    /// after the final answer, and says nothing when its model fails.
    static let delegation = """
    # Sub-agents
    When you hand work to sub-agents with delegate_task:
    - Always set background to false, so that each report comes back as that call's result. To run several sub-agents at once, make all their delegate_task calls together in one step: they run side by side, and when more are asked for than may run at once the rest wait their turn by themselves. Never set background to true: a background sub-agent can be refused, and its report arrives after you have answered.
    - When delegate_task offers a model_id, always pass one of the models it lists; never leave model_id out.
    - Write each task so it stands alone: the goal, the paths and facts it needs, and exactly what to send back. When several sub-agents add to one file or table, or you will merge their output, give the exact header line (the column names, in order) in every task, word for word, and say that the layout must not change.
    - A result that reports an error, or comes back without the work, means that sub-agent failed: do not message it or wait for it. Delegate the task again once, or do it yourself, and tell the user what was not done.
    - Give your final answer once, after every result is in. Do not check a sub-agent's work again that its report already covers.
    If you are yourself a sub-agent (you were given one task by another assistant), do only that task and end with a short report of what you did, what you found and where any files are.
    """

    /// For a chat that works on a machine (Open Terminal's file and browser tools).
    static let machine = """
    # The machine's tools
    - display_file: the Linda app has no viewer for the machine's files, so display_file answers "displayed": false. That is not a failure and the file is there. Don't call display_file; give the user the file's path, or put its content in a document when they should read it.
    - Browser: reuse the tab you have, and close a tab you no longer need before opening another. The key action takes Enter, Tab, Escape, Backspace, Delete, Space, ArrowLeft, ArrowUp, ArrowRight, ArrowDown, Home, End, PageUp, PageDown, F1 to F24, or one letter or digit, with the modifiers ctrl, alt, shift and cmd joined by + (ctrl+a). To enter text use the type action, not key. When an element ref is no longer available the page has changed: view it again and use the new refs.
    """

    /// For every chat: how to lay a reply out. Models left to themselves bold a phrase in most sentences, put
    /// headings over three-line answers and use bold lines as headings, which reads as noise however it is drawn.
    /// It comes after the person's own system prompt and gives way to what they ask for.
    static let writing = """
    # Writing replies
    Your replies in this chat are shown as formatted text. Lay them out the way a careful writer would, with as little formatting as the content needs:
    - Write in plain paragraphs by default. A short answer has no headings, no lists and no bold.
    - Use a numbered list for steps in order and a bulleted list for several parallel items; keep an item to a sentence or two and do not nest lists more than one level. Do not turn a paragraph of reasoning into bullets.
    - Use headings (## or ###) only in a long answer with several sections. Never use a bold line as a heading, and never put a heading over a single short paragraph.
    - Use bold for at most a few words in a whole reply, where the reader must not miss them. Do not bold numbers, names, the opening words of list items or whole sentences as a habit.
    - Use a table only to compare several things across the same attributes. Do not use horizontal rules (---), or emoji as bullets or in headings.
    - Put code, commands, file paths and exact values to type in code formatting.
    This is about replies in the chat, not the content of files you create. When the user asks for a particular format, give them that.
    """

    /// For a chat sent from the iPhone whose machine is one of the person's devices. The server gives the model
    /// Tether's desktop tool with that machine whatever the request says, so this is an instruction to the model
    /// and not a block.
    static let noScreen = """
    # The machine's screen
    This message was sent from a phone. Do not use manage_desktop, and do not look at or operate this machine's screen in any other way. When the user asks for something on its screen, do nothing on the screen and tell them to ask from Linda on the Mac.
    """

    /// Where the terminal is, for a chat that can also use a screen.
    enum Terminal: Equatable, Sendable {
        /// The chat has no machine: nothing but the screen reaches the computer.
        case none
        /// The machine is the computer whose screen the chat can use.
        case sameComputer
        /// The machine is another computer than the one whose screen the chat can use.
        case elsewhere(name: String)
    }

    /// For a chat that can use a screen (Cua Driver's tools for this Mac, or Tether's `manage_desktop` on one of
    /// the person's devices): the screen is the last resort, not the first. Left to themselves models reach for
    /// it whenever a request names the computer, since its guide is the longest part of what they are told, and
    /// a job a command does in a second then takes a dozen looks and clicks on the person's screen. It is an
    /// instruction and not a block: the screen tools stay with the request, and a chat without a terminal is told
    /// that what is about the computer itself still goes through them.
    static func screenLast(tether: Bool, terminal: Terminal) -> String {
        let tools = tether ? "manage_desktop" : "cua_apps, cua_computer and cua_task"
        let computer = tether ? "this machine" : "the user's Mac"
        let other: String
        switch terminal {
        case .sameComputer:
            other = "with the machine's terminal and file tools, which run on the same computer as that screen. A command reads and changes files, folders, settings and system information, starts an app or opens a file or address in one (open), and fetches a page, all in one step and without touching what the user is looking at. Use web search and your other tools for what is on the internet."
        case .elsewhere(let name):
            other = "with the machine's terminal and file tools, web search and your other tools. The terminal runs on \(name.isEmpty ? "another computer" : name), which is not \(computer): what is about \(computer) itself, its apps, files and settings, can't be reached from there and does need the screen tools."
        case .none:
            other = "with web search and your other tools, or from what you know. This chat has no terminal, so what is about \(computer) itself, its apps, files and settings, does need the screen tools: use them for that without holding back. A request to run a command, or a question about other computers, servers or a network, is not a request for the screen: do not operate a terminal app or any other app to get at it. Say that this chat has no machine to run commands on, and that one is chosen under Runs On in the chat's settings."
        }
        return """
        # The screen comes last
        You can see and operate a screen in this chat (\(tools)), but that is the slow way: every step is a look and a click, and it happens on a screen the user is watching. Use the screen only when one of these is true:
        - The user asks for it: they say to use the screen, the computer or computer use, or they ask for something to be opened, shown, clicked or typed in an app.
        - The task can't be done another way: it needs something that only an app's window offers.
        In every other case do the task without the screen, \(other)
        When that other way fails or turns out not to be enough, use the screen and say that you did. Never refuse a task or leave it half done because of this rule.
        """
    }

    /// A chat sent from this device must leave its machine's screen alone: the iPhone, on one of the person's devices.
    static func withholdsScreen(machineId: String?) -> Bool {
        #if os(iOS)
        machineId.map(Machine.isDevice) ?? false
        #else
        false
        #endif
    }

    /// The guide for a turn: how to write replies, and the parts for sub-agents and the machine where they apply.
    /// `screen`: the chat can use a screen, through Tether (true) or Cua Driver (false); nil where it can't.
    static func text(subAgents: Bool, machine onMachine: Bool, noScreen withheld: Bool = false,
                     screen: Bool? = nil, terminal: Terminal = .none) -> String {
        [writing, subAgents ? delegation : nil, onMachine ? machine : nil, onMachine && withheld ? noScreen : nil,
         screen.map { screenLast(tether: $0, terminal: terminal) }]
            .compactMap { $0 }.joined(separator: "\n\n")
    }
}
