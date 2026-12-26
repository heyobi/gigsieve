import AVFoundation
import OfferKit
import SwiftUI

/// One question for everyone; everything else is behind Advanced.
struct SettingsView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    goal(.easy, "More orders", "Good when it is slow", "hare")
                    goal(.balanced, "Balanced", "A fair hour for your time", "scalemass")
                    goal(.high, "Top pay only", "Fewer orders, better ones", "crown")
                    if model.profile.goal == .custom {
                        goal(.custom, "My own limits", "Set in Advanced", "slider.horizontal.3")
                    }
                } header: { Text("How picky should I be?") } footer: {
                    Text(model.activePlatform == .amazonFlex
                         ? "Dollars per hour, counting the way to the station, before gas. Only blocks above this make a sound."
                         : model.plan == .pro
                         ? "Dollars per hour after car costs. Pro raises or lowers this with the time of day and your week."
                         : "Dollars per hour after car costs. Time and miles both count.")
                }
                Section {
                    Stepper(value: $model.profile.vehicle.mpg, in: 8...120, step: 1) {
                        LabeledContent("My car", value: String(format: "%.0f mpg", model.profile.vehicle.mpg))
                    }
                    Stepper(value: $model.profile.vehicle.gasPrice, in: 2...9, step: 0.1) {
                        LabeledContent("Gas price", value: String(format: "$%.2f", model.profile.vehicle.gasPrice))
                    }
                } footer: {
                    Text(String(format: "About $%.2f a mile, with $%.2f for tires, oil and wear.",
                                model.profile.costPerMile, model.profile.vehicle.wearPerMile))
                }
                Section {
                    Toggle("Say it out loud", isOn: $model.speak)
                    if model.speak {
                        Picker("Voice language", selection: $model.voice) {
                            Text("Same as iPhone").tag(VoiceLanguage?.none)
                            ForEach(VoiceLanguage.allCases.filter { AVSpeechSynthesisVoice(language: $0.rawValue) != nil }, id: \.self) {
                                Text($0.name).tag(VoiceLanguage?.some($0))
                            }
                        }
                        Button("Hear an example", systemImage: "speaker.wave.2") { model.previewVoice() }
                    }
                }
                Section {
                    NavigationLink { AreasView() } label: {
                        LabeledContent("Areas I'd rather avoid", value: model.profile.avoidAreas.map { $0.isEmpty ? "none" : "\($0.count)" } ?? "none")
                    }
                }
                Section {
                    Toggle("Use Apple Maps", isOn: $model.useMaps)
                } footer: {
                    Text("Finds out whether an order ends near restaurants or in a quiet area, and how long the way to an Amazon station takes right now. For this Apple receives the address and your location. Off, everything stays on this phone.")
                }
                Section { PlacePicker() } footer: { if let t = PlacePicker.note(model.profile) { Text(t) } }
                Section {
                    Button { model.showPro = true } label: {
                        LabeledContent { Text(model.plan == .pro ? "Unlocked" : "Pay once") } label: { Label("Gigsieve Pro", systemImage: "sparkles") }
                    }
                    .tint(.primary)
                }
                Section {
                    NavigationLink("Advanced") { AdvancedView() }
                    NavigationLink("Battery and diagnostics") { DiagnosticsView() }
                }
                Section("Privacy") {
                    Text("Everything is read and decided on this phone. No screen recording is saved or sent, and we receive nothing. Only if you switch on Apple Maps does Apple get addresses to look up. Gigsieve never taps or logs in for you. The text of the last 50 offers and the finished trips you open stay on this phone.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Settings")
        }
    }

    private func goal(_ g: DriverProfile.Goal, _ title: String, _ detail: String, _ icon: String) -> some View {
        let on = (model.profile.goal ?? .balanced) == g
        return Button { model.profile.goal = g } label: {
            HStack(spacing: 14) {
                Image(systemName: icon).font(.title3).frame(width: 30).foregroundStyle(Theme.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline).foregroundStyle(Color.primary)
                    Text(detail).font(.subheadline).foregroundStyle(Color.secondary)
                }
                Spacer()
                if g != .custom {
                    Text(String(format: "$%.0f+", g.perHour)).font(.headline).monospacedDigit().foregroundStyle(Color.secondary)
                }
                Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.title3)
                    .foregroundStyle(on ? Theme.accent : Color(.tertiaryLabel))
            }
            .padding(.vertical, 6)
        }
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

struct AdvancedView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Form {
            Section {
                Toggle("Use my own limits", isOn: Binding(get: { model.profile.goal == .custom },
                                                          set: { model.profile.goal = $0 ? .custom : .balanced }))
                if model.profile.goal == .custom {
                    Stepper(value: $model.profile.rules.minPerHour, in: 10...60, step: 1) {
                        LabeledContent("Minimum per hour", value: String(format: "$%.0f", model.profile.rules.minPerHour))
                    }
                    Stepper(value: $model.profile.rules.minPerMile, in: 0.5...4, step: 0.1) {
                        LabeledContent("Minimum per mile", value: String(format: "$%.2f", model.profile.rules.minPerMile))
                    }
                    Stepper(value: $model.profile.rules.maxMiles, in: 2...40, step: 1) {
                        LabeledContent("Longest trip", value: String(format: "%.0f mi", model.profile.rules.maxMiles))
                    }
                    Stepper(value: $model.profile.rules.minPay, in: 0...20, step: 0.5) {
                        LabeledContent("Minimum pay", value: String(format: "$%.2f", model.profile.rules.minPay))
                    }
                }
            } footer: { Text("Your own limits replace the three levels. An offer that breaks one of them is a SKIP or a close call.") }
            Section {
                Stepper(value: Binding(get: { model.profile.shopPace ?? 1 }, set: { model.profile.shopPace = $0 }), in: 0.8...2, step: 0.05) {
                    LabeledContent("Shopping takes me", value: pace)
                }
                Stepper(value: $model.profile.vehicle.wearPerMile, in: 0...0.5, step: 0.01) {
                    LabeledContent("Tires, oil, wear per mile", value: String(format: "$%.2f", model.profile.vehicle.wearPerMile))
                }
                Stepper(value: Binding(get: { model.profile.stationMinutes }, set: { model.profile.blockTravelMinutes = $0 }), in: 0...60, step: 5) {
                    LabeledContent("Way to an Amazon station", value: String(format: "%.0f min", model.profile.stationMinutes))
                }
            } header: { Text("You and your car") } footer: {
                Text("Pro replaces the shopping time with what it learns from your finished trips.")
            }
            if model.profile.prop22 {
                Section {
                    Picker("My week so far", selection: Binding(get: { model.profile.weekMode ?? .auto },
                                                                set: { model.profile.weekMode = $0 })) {
                        Text("Automatic").tag(DriverProfile.WeekMode.auto)
                        Text("Below the guarantee").tag(DriverProfile.WeekMode.below)
                        Text("Above the guarantee").tag(DriverProfile.WeekMode.above)
                    }
                    Stepper(value: $model.weeklyHoursGoal, in: 5...70, step: 1) {
                        LabeledContent("Hours online per week", value: String(format: "%.0f", model.weeklyHoursGoal))
                    }
                } header: { Text("Prop 22 (Pro)") } footer: {
                    Text("Automatic works it out from the finished trips Gigsieve has read.")
                }
            }
            Section {
                ForEach([Platform.uberEats, .amazonFlex, .doorDash, .instacart, .grubhub], id: \.self) { p in
                    Toggle(p.displayName, isOn: Binding(get: { model.myApps.contains(p.prop22Group) },
                                                        set: { if $0 { model.myApps.insert(p.prop22Group) } else { model.myApps.remove(p.prop22Group) } }))
                }
            } header: { Text("Apps I drive for") } footer: {
                Text("Gigsieve switches between these by itself, by the page on your screen.")
            }
        }
        .navigationTitle("Advanced")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var pace: String {
        let d = ((model.profile.shopPace ?? 1) - 1) * 100
        return abs(d) < 1 ? "as shown" : String(format: "%.0f%% %@", abs(d), d > 0 ? "longer" : "less time")
    }
}

/// Places the driver would only go to for more money. Found by the words on the card.
struct AreasView: View {
    @EnvironmentObject var model: AppModel
    @State private var new = ""

    private var areas: [String] { model.profile.avoidAreas ?? [] }

    var body: some View {
        Form {
            Section {
                Stepper(value: Binding(get: { model.profile.areaExtra }, set: { model.profile.avoidExtra = $0 }), in: 1...20, step: 1) {
                    LabeledContent("Must pay this much more", value: String(format: "$%.0f", model.profile.areaExtra))
                }
            } footer: { Text("An order that goes there, or is picked up there, is judged as if it paid this much less.") }
            Section {
                if model.profile.state == "CA" {
                    Toggle(Areas.downtownLA, isOn: Binding(get: { areas.contains(Areas.downtownLA) },
                                                           set: { on in model.profile.avoidAreas = areas.filter { $0 != Areas.downtownLA } + (on ? [Areas.downtownLA] : []) }))
                }
                ForEach(areas.filter { $0 != Areas.downtownLA }, id: \.self) { Text($0) }
                    .onDelete { at in
                        let own = areas.filter { $0 != Areas.downtownLA }
                        let gone = Set(at.map { own[$0] })
                        model.profile.avoidAreas = areas.filter { !gone.contains($0) }
                    }
                HStack {
                    TextField("Street, town or store", text: $new).onSubmit(add)
                    Button("Add", action: add).disabled(trimmed.count < 3)
                }
            } footer: { Text("Gigsieve looks for these words in the addresses on the offer card. Downtown is told by its street names, so an order can slip through when the card shows no street.") }
        }
        .navigationTitle("Areas to avoid")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var trimmed: String { new.trimmingCharacters(in: .whitespaces) }

    private func add() {
        guard trimmed.count >= 3 else { return }
        if !areas.contains(where: { $0.lowercased() == trimmed.lowercased() }) { model.profile.avoidAreas = areas + [trimmed] }
        new = ""
    }
}

/// State, and the city where the city has rules or wages of its own.
struct PlacePicker: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Picker("I drive in", selection: Binding(get: { model.profile.state ?? "" },
                                                set: { model.profile.move(to: $0.isEmpty ? nil : $0) })) {
            if model.profile.state == nil { Text("Choose a state").tag("") }
            ForEach(Region.states) { Text($0.name).tag($0.code) }
        }
        let cities = Region.cities(model.profile.state)
        if !cities.isEmpty {
            Picker("Pickup city", selection: Binding(get: { model.profile.city ?? "" },
                                                     set: { model.profile.city = $0.isEmpty ? nil : $0 })) {
                Text("Elsewhere in \(Region.name(model.profile.state) ?? "the state")").tag("")
                ForEach(cities, id: \.self) { Text($0).tag($0) }
            }
        }
    }

    static func note(_ p: DriverProfile) -> String? {
        switch p.payRule {
        case .prop22:
            let t = Prop22Table.at(Date())
            return String(format: "Prop 22: at least $%.2f for each hour on orders plus $%.2f a mile, before tips, counted over the week.", t.hourlyFloor(city: p.city), t.perMile)
        case .seattle:
            return String(format: "Seattle: apps must pay a minimum for every order, before tips. For 20 minutes and 4 miles about $%.2f.", Region.seattleMinimum(minutes: 20, miles: 4, at: Date()))
        case .newYorkCity:
            return String(format: "New York City: a minimum of $%.2f an hour before tips, since April 2026. It is counted over your time and not on one offer, so it does not change the answer.", Region.newYorkCityHour)
        case nil:
            return p.state == nil ? "Some places have pay rules of their own." : "Offers are judged by your time, your miles and your car. Check your gas price above."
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
            Text("Where do you drive?").font(.headline)
            HStack { PlacePicker().labelsHidden() }.pickerStyle(.menu).buttonStyle(.bordered)
            Spacer()
            Button {
                model.consented = true
            } label: {
                Text("I understand, continue").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 14)
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.accent)
            .disabled(model.profile.state == nil)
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
