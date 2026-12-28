import Foundation

extension UsageStore {
    private func pilaWeekDestination(offset: Int) -> Date? {
        guard let monday = resolvedWeekMonday else { return nil }
        return TimeLogic.steppedWeekMonday(from: monday, offset: offset,
                                           upperBoundKey: currentCalendarIdentity().weekStartDayKey)
    }

    func pilaStepTimeContext(range: TimeRange, offset: Int) {
        guard offset != 0 else { return }
        reconcileClockAndTimeZoneIfNeeded()
        if range == .week {
            guard let monday = pilaWeekDestination(offset: offset) else { return }
            let target = AppDate.civilFromDays(AppDate.localCivilDay(monday))
            let months = (target.year - viewingYear) * 12 + target.month - viewingMonth
            if months != 0 { navigateMonth(offset: months) }
            guard viewingYear == target.year, viewingMonth == target.month else { return }
            // Month navigation clears the pin. Restore it before asking the
            // store to project overlaps, partial data and estimates for this week.
            assign(\.selectedWeekMonday, monday)
            navigateTimeWeek(offset: 0)
            return
        }
        guard pilaCanStepTime(range: range, offset: offset) else { return }
        if range == .month { navigateMonth(offset: offset) }
        else { navigateTimeYear(offset: offset) }
    }

    func pilaCanStepTime(range: TimeRange, offset: Int) -> Bool {
        guard offset != 0 else { return false }
        switch range {
        case .week:
            return pilaWeekDestination(offset: offset) != nil
        case .month:
            let now = currentCalendarIdentity()
            return offset >= (1970 - viewingYear) * 12 + 1 - viewingMonth &&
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
