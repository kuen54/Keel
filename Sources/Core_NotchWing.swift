import Foundation

// MARK: - Notch Live Telemetry Wing Resolution (waiting(tool) > streaming > thinking > done > fallback)

public enum NotchCompactRightMode: Equatable, Sendable {
    case waiting(sessionId: String, workspace: String, surface: String?, needsConfirm: Bool, toolTag: String?)
    case streaming(tps: Double)
    case thinking(count: Int)
    case done(sessionId: String, workspace: String, surface: String?)
    case fallbackValue

    public var leftWorkspace: String? {
        switch self {
        case .waiting(_, let ws, _, _, _), .done(_, let ws, _): return ws
        case .streaming, .thinking, .fallbackValue: return nil
        }
    }
}

public enum NotchCompactWingPresentation: Equatable, Sendable {
    case alert(NotchWingPresentation, abbreviatedToolTag: String?)
    case streaming(tps: Double)
    case thinking(count: Int)
    case done(NotchWingPresentation)
    case fallbackValue

    public var leftWorkspace: String? {
        switch self {
        case .alert(let p, _), .done(let p): return p.workspace
        case .streaming, .thinking, .fallbackValue: return nil
        }
    }
}

public enum NotchLiveTelemetryWingResolver {
    public static func resolve(
        activeWing: NotchWingKind?,
        waitingToolName: String?,
        liveTPS: LiveTPSSnapshot
    ) -> NotchCompactRightMode {
        if case .waiting(let sid, let ws, let surf, let needsConfirm) = activeWing {
            let trimmed = waitingToolName?.trimmingCharacters(in: .whitespacesAndNewlines)
            let tag = (trimmed?.isEmpty == false) ? LiveWaitingToolGate.abbreviateToolName(trimmed!) : nil
            return .waiting(sessionId: sid, workspace: ws, surface: surf, needsConfirm: needsConfirm, toolTag: tag)
        }
        if liveTPS.shouldShowInNotch {
            return .streaming(tps: liveTPS.currentTPS)
        }
        if liveTPS.isPrefillThinking {
            let n = liveTPS.thinkingSessionCount > 0 ? liveTPS.thinkingSessionCount : liveTPS.activeGeneratingCount
            return .thinking(count: max(1, n))
        }
        if case .done(let sid, let ws, let surf) = activeWing {
            return .done(sessionId: sid, workspace: ws, surface: surf)
        }
        return .fallbackValue
    }

    /// Stage 2 typed wing resolver separating `ownerSessionKey` from `triggerSource` and `delegationKey`,
    /// preserving exact priority: `alert > streaming > thinking > done > fallbackValue`.
    public static func resolvePresentation(
        activePresentation: NotchWingPresentation?,
        liveTPS: LiveTPSSnapshot
    ) -> NotchCompactWingPresentation {
        if let p = activePresentation, !p.isDone {
            let rawTool = p.toolTag?.trimmingCharacters(in: .whitespacesAndNewlines)
            let abbr = (rawTool?.isEmpty == false) ? LiveWaitingToolGate.abbreviateToolName(rawTool!) : nil
            return .alert(p, abbreviatedToolTag: abbr)
        }
        if liveTPS.shouldShowInNotch {
            return .streaming(tps: liveTPS.currentTPS)
        }
        if liveTPS.isPrefillThinking {
            let n = liveTPS.thinkingSessionCount > 0 ? liveTPS.thinkingSessionCount : liveTPS.activeGeneratingCount
            return .thinking(count: max(1, n))
        }
        if let p = activePresentation, p.isDone {
            return .done(p)
        }
        return .fallbackValue
    }
}
