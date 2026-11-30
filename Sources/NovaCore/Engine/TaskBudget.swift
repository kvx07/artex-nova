import Foundation

/// Task-level spend gate. A budget of 0 means the limit is not configured.
/// Crossing the limit stops the task (fail closed). Entering the last tenth of
/// the token budget, or the last turn, refuses new worker intents.
public enum TaskBudget {
    public enum Decision: Equatable, Sendable {
        case proceed
        case wrapUp(String)
        case exhausted(String)
    }

    public static func decide(tokensUsed: Int, tokenBudget: Int, turnsUsed: Int, turnBudget: Int) -> Decision {
        if tokenBudget > 0, tokensUsed >= tokenBudget {
            return .exhausted("token 预算已用尽（\(tokensUsed)/\(tokenBudget)）")
        }
        if turnBudget > 0, turnsUsed >= turnBudget {
            return .exhausted("轮次预算已用尽（\(turnsUsed)/\(turnBudget)）")
        }
        if tokenBudget > 0, tokensUsed * 10 >= tokenBudget * 9 {
            return .wrapUp("token 预算进入收尾（\(tokensUsed)/\(tokenBudget)），不再派发 worker")
        }
        if turnBudget > 0, turnBudget > 1, turnsUsed + 1 >= turnBudget {
            return .wrapUp("轮次预算进入收尾（\(turnsUsed)/\(turnBudget)），不再派发 worker")
        }
        return .proceed
    }
}
