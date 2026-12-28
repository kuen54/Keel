import SwiftUI

// The shared shells own state machines, source attribution, routing and clocks.
// These values are the complete inputs at the page boundary.

/// Revisions identify the data and action epoch rendered on screen. Hover and
/// countdown ticks are deliberately local to the components that display them.
struct PilaRenderContext: Equatable {
    let revision: UInt64
    let effectiveUsageSources: Set<AgentSource>
    let usageFilter: UsageSourceFilter
    let deviceScopeRevision: UInt64
    let theme: AGYTheme.CacheKey
    let language: AppLanguage
}
