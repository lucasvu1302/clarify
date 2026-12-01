import ClarifyDomain

/// Where Storage Map is in the folder tree: the folders entered from the root, the last one shown, and the folders Back
/// left, to go Forward to again.
struct StorageMapNavigation {
    private(set) var stack: [StorageMapNode]
    private(set) var forward: [StorageMapNode]

    init(stack: [StorageMapNode] = [], forward: [StorageMapNode] = []) {
        self.stack = stack
        self.forward = forward
    }

    /// The tree's root alone, or nothing while there is no tree.
    init(root: StorageMapNode?) {
        self.init(stack: root.map { [$0] } ?? [])
    }

    /// Whether Back has a folder to go back to.
    var canGoBack: Bool { stack.count > 1 }

    /// Whether Forward has a folder to go to.
    var canGoForward: Bool { !forward.isEmpty }

    /// Whether the breadcrumb's folder at `index` is one to go back to rather than the folder shown.
    func canJump(to index: Int) -> Bool { index < stack.count - 1 }

    /// Enters `child`; Forward then has nowhere to go.
    mutating func enter(_ child: StorageMapNode) {
        stack.append(child)
        forward.removeAll()
    }

    /// Goes back to the folder before the last, keeping the last to go Forward to; nothing at the root. Callers ask
    /// `canGoBack` first, so a Back that goes nowhere leaves the screen's state unwritten, as before.
    mutating func goBack() {
        guard canGoBack else { return }
        let popped = stack.removeLast()
        forward.append(popped)
    }

    /// Goes Forward to the folder Back left last; nothing when there is none.
    mutating func goForward() {
        guard let next = forward.popLast() else { return }
        stack.append(next)
    }

    /// Goes back to the folder at `index` of the stack; nothing when it is the folder shown.
    mutating func jump(to index: Int) {
        guard canJump(to: index) else { return }
        stack = Array(stack.prefix(index + 1))
        forward.removeAll()
    }
}
