import Foundation

extension UsageStore {
    func pilaStepTimeContext(range: TimeRange, offset: Int) {
        guard pilaCanStepTime(range: range, offset: offset) else { return }
        switch range {
        case .week: navigateTimeWeek(offset: offset)
        case .month: navigateMonth(offset: offset)
        case .year: navigateTimeYear(offset: offset)
        }
    }

    func pilaCanStepTime(range: TimeRange, offset: Int) -> Bool {
        guard offset != 0 else { return false }
        switch range {
        case .week:
            // The current navigator enumerates only weeks intersecting the viewing month.
            let weeks = TimeLogic.weeksOfMonth(year: viewingYear, month: viewingMonth)
            guard let monday = resolvedWeekMonday, let i = TimeLogic.weekIndex(of: monday, in: weeks) else { return false }
            return offset >= -i && offset < weeks.count - i
        case .month:
            let now = currentCalendarIdentity()
            return offset > -(viewingYear - 1) * 12 - viewingMonth &&
                offset <= (now.year - viewingYear) * 12 + now.month - viewingMonth
        case .year:
            return offset >= 1970 - viewingTimeYear && offset <= currentCalendarYear - viewingTimeYear
        }
    }

    func pilaTimeRangeLabel(range: TimeRange) -> String {
        switch range {
        case .week:
            guard let monday = resolvedWeekMonday else { return viewingMonthCompactLabel }
            let days = TimeLogic.weekDayKeys(monday: monday)
            guard let first = days.first, let last = days.last else { return viewingMonthCompactLabel }
            return "\(first.suffix(5))–\(last.suffix(5))".replacingOccurrences(of: "-", with: ".")
        case .month: return viewingMonthCompactLabel
        case .year: return String(viewingTimeYear)
        }
    }
}
