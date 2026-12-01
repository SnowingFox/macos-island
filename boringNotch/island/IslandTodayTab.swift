//
//  IslandTodayTab.swift
//  Island
//
//  Today's calendar events and the weather, in CodeIsland's style.
//

import CodeIsland
import EventKit
import SwiftUI

struct IslandTodayTab: View {
    @ObservedObject private var calendar = CalendarManager.shared
    @ObservedObject private var weather = WeatherManager.shared

    private static let listMaxHeight: CGFloat = 240

    var body: some View {
        VStack(spacing: 6) {
            header
            content
        }
        .padding(.vertical, 4)
        .task {
            // Today, fetched when the tab opens; EventKit changes arrive via
            // CalendarManager's own store observer.
            if !Calendar.current.isDateInToday(calendar.currentWeekStartDate) {
                await calendar.updateCurrentDate(Date())
            }
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text(Date().formatted(.dateTime.weekday(.wide).month(.abbreviated).day()))
                .font(.system(size: 13, weight: .bold, design: .monospaced))
                .foregroundStyle(IslandStyle.primaryText)
            Spacer()
            if weather.weather.isLoaded {
                HStack(spacing: 5) {
                    Image(systemName: weather.weather.condition.sfSymbol)
                        .font(.system(size: 11, weight: .semibold))
                    Text("\(Int(weather.weather.temperature.rounded()))°")
                        .font(IslandStyle.mono(12, weight: .semibold))
                    if !weather.weather.cityName.isEmpty {
                        Text(weather.weather.cityName)
                            .font(IslandStyle.mono(11))
                            .foregroundStyle(IslandStyle.secondaryText)
                            .lineLimit(1)
                    }
                }
                .foregroundStyle(IslandStyle.primaryText)
            }
        }
        .padding(.horizontal, 8)
        .padding(.top, 2)
    }

    @ViewBuilder
    private var content: some View {
        switch calendar.calendarAuthorizationStatus {
        case .fullAccess, .authorized:
            eventList
        case .notDetermined:
            IslandCard {
                HStack(spacing: 10) {
                    IslandChip("CALENDAR", color: IslandStyle.link)
                    Text("Show today's events here")
                        .font(IslandStyle.mono(12))
                        .foregroundStyle(IslandStyle.secondaryText)
                    Spacer()
                    IslandButton("Allow", role: .primary) {
                        Task { await calendar.checkCalendarAuthorization() }
                    }
                }
            }
        default:
            IslandCard {
                HStack(spacing: 10) {
                    IslandChip("NO ACCESS", color: IslandStyle.warning)
                    Text("Calendar access is off in System Settings")
                        .font(IslandStyle.mono(12))
                        .foregroundStyle(IslandStyle.secondaryText)
                    Spacer()
                    IslandButton("Open", role: .secondary, systemImage: "gear") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                }
            }
        }
    }

    private var eventList: some View {
        let events = calendar.events
            .filter { Calendar.current.isDateInToday($0.start) || $0.isAllDay || $0.end > Date() }
            .sorted { ($0.isAllDay ? 0 : 1, $0.start) < ($1.isAllDay ? 0 : 1, $1.start) }
        return Group {
            if events.isEmpty {
                IslandCard {
                    HStack(spacing: 8) {
                        IslandChip("FREE", color: IslandStyle.accent)
                        Text("Nothing else on the calendar today")
                            .font(IslandStyle.mono(12))
                            .foregroundStyle(IslandStyle.secondaryText)
                    }
                }
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: 4) {
                        ForEach(events) { event in
                            IslandEventRow(event: event)
                        }
                    }
                }
                .frame(maxHeight: Self.listMaxHeight)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct IslandEventRow: View {
    let event: EventModel
    @State private var hovering = false

    private var status: (label: String, color: Color) {
        let now = Date()
        if case .reminder(let done) = event.type {
            return done ? ("DONE", IslandStyle.inactive) : ("TODO", IslandStyle.warning)
        }
        if event.isAllDay { return ("ALL DAY", IslandStyle.link) }
        if event.start <= now && event.end > now { return ("NOW", IslandStyle.accent) }
        if event.end <= now { return ("ENDED", IslandStyle.inactive) }
        return (event.start.formatted(date: .omitted, time: .shortened), .white.opacity(0.75))
    }

    var body: some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 1.5)
                .fill(Color(nsColor: event.calendar.color))
                .frame(width: 3, height: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(event.title)
                    .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(event.end <= Date() && !event.isAllDay ? IslandStyle.tertiaryText : IslandStyle.primaryText)
                    .lineLimit(1)
                if let location = event.location, !location.isEmpty {
                    Text(location)
                        .font(IslandStyle.mono(10.5))
                        .foregroundStyle(IslandStyle.tertiaryText)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 6)
            IslandChip(status.label, color: status.color)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(hovering ? IslandStyle.cardFillHover : IslandStyle.cardFill)
        )
        .onHover { hovering = $0 }
        .onTapGesture {
            if let url = event.url { NSWorkspace.shared.open(url) }
        }
    }
}
