import Foundation
import TheGuardCore

// The person's last word over agents. The engine behind it fills in `Watch.agents`.
extension Watch {
    func act(_ a: AgentAct, on turn: AgentTurn) {}
    func resume(turn: AgentTurn) {}
    /// "Worth telling me" and "Not worth it".
    func judged(_ s: SignalNote, worth: Bool) {}
    /// Empty means it is in use now. Otherwise, why not.
    func propose(_ r: Rubric) -> [String] { ["Not ready."] }
    /// How a change would have done this week, without using it.
    func trial(_ r: Rubric) -> Trial { Trial() }
}
