// Single global mutex: only one claude -p at a time (daily analysis + deploy checkpoints share it).
// Semantics: skip-if-busy, not a queue — callers are timer-driven and retry on the next tick.
public actor JobGate {
    private var busy = false
    public init() {}
    public func tryAcquire() -> Bool { if busy { return false }; busy = true; return true }
    public func release() { busy = false }
}
