// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation
import os

/// Dates as the app writes them. Formatters are made once per pattern, locale and calendar and then reused, since
/// they are slow to make. Pure apart from that cache.
enum DateText {
    /// `date` in a fixed English pattern such as "MMMM d" or "HH:mm" (History's wording).
    static func fixed(_ date: Date, _ pattern: String, calendar: Calendar) -> String {
        format(date, key: "fixed|" + pattern, locale: Locale(identifier: "en_US_POSIX"), calendar: calendar) {
            $0.dateFormat = pattern
        }
    }

    /// `date` from a template ("jmm", "dMMM") in the user's locale.
    fileprivate static func localized(_ date: Date, template: String, calendar: Calendar, locale: Locale) -> String {
        format(date, key: "template|" + template, locale: locale, calendar: calendar) {
            $0.setLocalizedDateFormatFromTemplate(template)
        }
    }

    /// A moment in the last day or so: "just now", "1 minute ago", "5 minutes ago", "today at 14:20",
    /// "yesterday at 14:20", "on 3 Dec at 14:20" (the clock and the day in the user's locale).
    static func moment(_ date: Date, now: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        let seconds = now.timeIntervalSince(date)
        if seconds < 60 { return "just now" }
        if seconds < 3_600 {
            let minutes = Int(seconds / 60)
            return minutes == 1 ? "1 minute ago" : "\(minutes) minutes ago"
        }
        let clock = localized(date, template: "jmm", calendar: calendar, locale: locale)
        if calendar.isDate(date, inSameDayAs: now) { return "today at \(clock)" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return "yesterday at \(clock)"
        }
        let template = calendar.isDate(date, equalTo: now, toGranularity: .year) ? "dMMM" : "dMMMy"
        return "on \(localized(date, template: template, calendar: calendar, locale: locale)) at \(clock)"
    }

    /// How long ago, in days, months or years: "today", "yesterday", "5 days ago", "1 month ago", "8 months ago",
    /// "1 year ago", "14 months ago", "2 years ago". Months up to 23, except exactly 12 which reads "1 year ago";
    /// whole years from 24 months.
    static func age(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        let from = min(date, now)
        let months = calendar.dateComponents([.month, .day], from: from, to: now).month ?? 0
        if months == 0 {
            let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: from), to: calendar.startOfDay(for: now)).day ?? 0
            switch days {
            case ...0: return "today"
            case 1: return "yesterday"
            default: return "\(days) days ago"
            }
        }
        if months == 12 { return "1 year ago" }
        if months < 24 { return months == 1 ? "1 month ago" : "\(months) months ago" }
        return "\(months / 12) years ago"
    }

    // MARK: Cache

    /// Formatters by pattern, locale, calendar and time zone. DateFormatter is not marked Sendable, so every use of a
    /// cached one happens inside the lock.
    private static let formatters = OSAllocatedUnfairLock(uncheckedState: [String: DateFormatter]())

    private static func format(_ date: Date, key: String, locale: Locale, calendar: Calendar,
                               configure: (DateFormatter) -> Void) -> String {
        let fullKey = [key, locale.identifier, "\(calendar.identifier)", calendar.timeZone.identifier].joined(separator: "|")
        return formatters.withLockUnchecked { cache in
            let formatter: DateFormatter
            if let known = cache[fullKey] {
                formatter = known
            } else {
                formatter = DateFormatter()
                formatter.locale = locale
                formatter.calendar = calendar
                formatter.timeZone = calendar.timeZone
                configure(formatter)
                cache[fullKey] = formatter
            }
            return formatter.string(from: date)
        }
    }
}
