import DevTools
import Observation
import SwiftUI

@MainActor
@Observable
final class CronModel {
    var expression = "*/15 9-17 * * 1-5" { didSet { if expression != oldValue { update() } } }
    private(set) var cron: CronExpression?
    private(set) var message: String?
    private(set) var runs: [Date] = []

    static let examples: [(String, String)] = [
        ("Every minute", "* * * * *"), ("Every 5 minutes", "*/5 * * * *"), ("Every hour", "0 * * * *"),
        ("Every day at midnight", "0 0 * * *"), ("Weekdays at 9:00", "0 9 * * 1-5"),
        ("Every Sunday at 3:30", "30 3 * * 0"), ("First of the month", "0 0 1 * *"), ("Every quarter", "0 0 1 1,4,7,10 *"),
    ]

    init() { update() }

    func update() {
        message = nil
        do {
            let cron = try CronExpression(expression)
            self.cron = cron
            runs = cron.nextRuns(after: Date(), count: 10, calendar: .current)
        } catch {
            cron = nil
            runs = []
            message = expression.trimmingCharacters(in: .whitespaces).isEmpty ? nil : error.localizedDescription
        }
    }
}

struct CronView: View {
    @Bindable var model: CronModel

    var body: some View {
        Form {
            Section {
                HStack {
                    TextField("Schedule", text: $model.expression, prompt: Text("minute hour day month weekday"))
                        .font(.title3.monospaced())
                        .textFieldStyle(.roundedBorder)
                        .labelsHidden()
                    Menu("Examples") {
                        ForEach(CronModel.examples, id: \.1) { title, expression in
                            Button("\(title)   \(expression)") { model.expression = expression }
                        }
                    }
                    .fixedSize()
                }
                Grid(alignment: .leading, horizontalSpacing: 0) {
                    GridRow {
                        ForEach(["minute", "hour", "day (month)", "month", "day (week)"], id: \.self) {
                            Text($0).font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                if let message = model.message { ErrorLabel(message) }
                if let cron = model.cron {
                    Text(cron.description).font(.title3).textSelection(.enabled)
                }
            }
            if !model.runs.isEmpty {
                Section {
                    // Refreshes the list as times pass.
                    TimelineView(.everyMinute) { context in
                        Group {
                            ForEach(model.runs.filter { $0 > context.date }.prefix(10), id: \.self) { date in
                                LabeledContent {
                                    Text(date, format: .relative(presentation: .named))
                                } label: {
                                    Text(date.formatted(date: .complete, time: .shortened)).monospacedDigit()
                                }
                            }
                        }
                        .onChange(of: context.date) { model.update() }
                    }
                } header: {
                    Text("Next runs")
                } footer: {
                    Text("In this Mac’s time zone, \(TimeZone.current.identifier). Servers often use UTC.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } else if model.cron != nil {
                Section { Text("This schedule never runs, such as on February 30.").foregroundStyle(.secondary) }
            }
            Section("Syntax") {
                Text("""
                * any   ,  list (1,15)   -  range (1-5)   /  step (*/10)
                Names work for months (JAN–DEC) and days (SUN–SAT). Sunday is 0 or 7.
                When both day fields are set, either one matching runs it.
                @hourly, @daily, @weekly, @monthly and @yearly also work.
                """)
                .font(.callout)
                .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Cron")
    }
}
