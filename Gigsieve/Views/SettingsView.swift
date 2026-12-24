import OfferKit
import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        NavigationStack {
            Form {
                Section("Your rules (free)") {
                    Stepper(value: $model.profile.rules.minPerMile, in: 0.5...4, step: 0.1) {
                        LabeledContent("Minimum per mile", value: String(format: "$%.2f", model.profile.rules.minPerMile))
                    }
                    Stepper(value: $model.profile.rules.minPerHour, in: 10...60, step: 1) {
                        LabeledContent("Minimum per hour", value: String(format: "$%.0f", model.profile.rules.minPerHour))
                    }
                    Stepper(value: $model.profile.rules.maxMiles, in: 2...40, step: 1) {
                        LabeledContent("Longest trip", value: String(format: "%.0f mi", model.profile.rules.maxMiles))
                    }
                    Stepper(value: $model.profile.rules.minPay, in: 0...20, step: 0.5) {
                        LabeledContent("Minimum pay", value: String(format: "$%.2f", model.profile.rules.minPay))
                    }
                }
                Section("Your car and city") {
                    Stepper(value: $model.profile.costPerMile, in: 0.05...0.8, step: 0.01) {
                        LabeledContent("Fuel + wear per mile", value: String(format: "$%.2f", model.profile.costPerMile))
                    }
                    Toggle("California Prop 22", isOn: $model.profile.prop22)
                    if model.profile.prop22 {
                        Picker("My week so far", selection: Binding(get: { model.profile.weekMode ?? .auto },
                                                                    set: { model.profile.weekMode = $0 })) {
                            Text("Automatic").tag(DriverProfile.WeekMode.auto)
                            Text("Below the guarantee").tag(DriverProfile.WeekMode.below)
                            Text("Above the guarantee").tag(DriverProfile.WeekMode.above)
                        }
                        Text("Used by Pro. Below: the weekly top-up is likely, so time and miles count more than the pay shown. Automatic works it out from the finished trips Gigsieve has read, and ignores Prop 22 until there are some.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Picker("Pickup city", selection: Binding(get: { model.profile.city ?? "" },
                                                             set: { model.profile.city = $0.isEmpty ? nil : $0 })) {
                        Text("Los Angeles").tag("Los Angeles")
                        Text("West Hollywood").tag("West Hollywood")
                        Text("Elsewhere in California").tag("")
                    }
                    Stepper(value: $model.weeklyHoursGoal, in: 5...70, step: 1) {
                        LabeledContent("Hours online per week", value: String(format: "%.0f", model.weeklyHoursGoal))
                    }
                }
                Section {
                    Toggle("Spoken verdict", isOn: $model.speak)
                    Picker("Plan", selection: $model.plan) {
                        Text("Free").tag(AppModel.Plan.free)
                        Text("Pro (prototype switch)").tag(AppModel.Plan.pro)
                    }
                } header: { Text("Verdict") } footer: {
                    Text("Free and Pro run entirely on this phone and never contact a server. A future optional Coach subscription would add cloud backup and AI shift summaries.")
                }
                Section("Privacy") {
                    Text("Gigsieve reads only the text of offer cards while you watch, on this phone. It never logs in to your driver accounts, never taps, and never saves or sends screen images. The text of the last 50 offers is kept on this phone; you can see and clear it in Diagnostics.")
                        .font(.footnote).foregroundStyle(.secondary)
                    NavigationLink("Diagnostics") { DiagnosticsView() }
                }
            }
            .navigationTitle("Rules")
        }
    }
}

/// First launch: explicit consent before any screen reading (App Review 2.5.14).
struct ConsentView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            Spacer()
            Text("Gigsieve")
                .font(.system(size: 44, weight: .heavy, design: .rounded))
                .foregroundStyle(Theme.accent)
            Text("A second opinion on every delivery offer.")
                .font(.title2.weight(.semibold))
            VStack(alignment: .leading, spacing: 14) {
                Point(icon: "eye", text: "When you start watching, iOS shares your screen with Gigsieve and shows a red indicator. Stop any time.")
                Point(icon: "iphone", text: "Offer text is read on this phone. Screen images are never saved or sent.")
                Point(icon: "hand.raised", text: "Advice only. Gigsieve never taps, accepts or declines for you, and never asks for your driver login.")
                Point(icon: "checkmark.seal", text: "You decide. Your app's own rules and ratings still apply.")
            }
            Spacer()
            Button {
                model.consented = true
            } label: {
                Text("I understand, continue").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 14)
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.accent)
        }
        .padding(28)
        .frame(maxWidth: 620)
    }
}

private struct Point: View {
    var icon: String
    var text: String
    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon).font(.title3).foregroundStyle(Theme.accent).frame(width: 28)
            Text(text).font(.body)
        }
    }
}
