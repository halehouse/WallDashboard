import SwiftUI
import AppKit
import Security

/// First-run guide: location, background, Google Calendar, finish.
struct SetupAssistant: View {
    enum Step: Int, CaseIterable { case welcome, location, background, calendar, done }

    @ObservedObject var store: SettingsStore
    @ObservedObject var model: SettingsModel
    @State var step: Step
    @State private var copied = false
    var onShowNow: () -> Void
    var onClose: () -> Void
    var forSnapshot = false   // debug image: no ScrollView (ImageRenderer can't draw one)

    /// The Apps Script with this Mac's private key filled in.
    static func script(key: String) -> String {
        guard let url = Bundle.main.url(forResource: "google-apps-script", withExtension: "js"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return "" }
        return text.replacingOccurrences(of: "__KEY__", with: key)
    }

    /// A random key: 32 letters and digits.
    static func newKey() -> String {
        var bytes = [UInt8](repeating: 0, count: 16)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                ForEach(Step.allCases, id: \.self) { s in
                    Capsule().fill(s.rawValue <= step.rawValue ? Color.accentColor : Color.secondary.opacity(0.25))
                        .frame(height: 4)
                }
            }
            .padding(.horizontal, 28).padding(.top, 20)

            if forSnapshot {
                VStack(alignment: .leading, spacing: 16) { content }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(28)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) { content }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(28)
                }
            }

            Divider()
            HStack {
                if step != .welcome && step != .done { Button("Back") { go(-1) } }
                Spacer()
                switch step {
                case .calendar:
                    Button(store.s.googleFeedURL.isEmpty ? "Skip for Now" : "Next") { go(1) }
                        .keyboardShortcut(.defaultAction)
                case .done:
                    Button("Show the Dashboard Now") { onClose(); onShowNow() }
                    Button("Done") { onClose() }.keyboardShortcut(.defaultAction)
                default:
                    Button(step == .welcome ? "Get Started" : "Next") { go(1) }.keyboardShortcut(.defaultAction)
                }
            }
            .padding(.horizontal, 28).padding(.vertical, 16)
        }
        .frame(width: 620, height: 640)
        .onAppear { prepareKey() }
    }

    private func go(_ d: Int) {
        if let s = Step(rawValue: step.rawValue + d) { step = s }
    }

    private func prepareKey() {
        if model.feedURL.isEmpty && model.feedKey.isEmpty {
            // keep the same key until it's saved, so a script already pasted into Google still matches
            let pending = UserDefaults.standard.string(forKey: "pendingGoogleKey") ?? {
                let k = Self.newKey(); UserDefaults.standard.set(k, forKey: "pendingGoogleKey"); return k
            }()
            model.feedKey = store.s.googleFeedKey.isEmpty ? pending : store.s.googleFeedKey
        }
    }

    @ViewBuilder private var content: some View {
        switch step {
        case .welcome:
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 96, height: 96)
            Text("Welcome to Wall Dashboard").font(.largeTitle).bold()
            Text("When nobody has touched this Mac for a while, Wall Dashboard fills the screen with a clock, the weather, your calendar and a monthly view. Touch the mouse or keyboard and it goes away.")
                .fixedSize(horizontal: false, vertical: true)
            Text("Three quick steps: your location, a background picture and your Google Calendar. You can change all of it later from the TV icon in the menu bar > Settings.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)

        case .location:
            Text("Where are you?").font(.title).bold()
            Text("For the weather.").foregroundStyle(.secondary)
            LabeledContent("Location", value: store.s.locationName).font(.title3)
            HStack {
                TextField("Search for your town or city", text: $model.query).onSubmit { model.search() }
                    .textFieldStyle(.roundedBorder)
                Button("Search") { model.search() }
            }
            if !model.searchNote.isEmpty { Text(model.searchNote).foregroundStyle(.secondary) }
            ForEach(model.places) { p in
                Button { model.choose(p) } label: {
                    HStack { Text(p.name).fontWeight(.medium); Text(p.detail).foregroundStyle(.secondary); Spacer() }
                        .padding(.vertical, 4).contentShape(Rectangle())
                }.buttonStyle(.plain)
                Divider()
            }
            Picker("Temperature", selection: $store.s.fahrenheit) {
                Text("°F").tag(true); Text("°C").tag(false)
            }.pickerStyle(.segmented).frame(width: 260)
            Picker("Clock", selection: $store.s.use24h) {
                Text("12-hour").tag(false); Text("24-hour").tag(true)
            }.pickerStyle(.segmented).frame(width: 260)

        case .background:
            Text("Background").font(.title).bold()
            Text("The dashboard's panels float over a picture, like frosted glass.").foregroundStyle(.secondary)
            Picker("Background", selection: $store.s.background) {
                Text("Match my desktop picture").tag(AppSettings.Background.desktop)
                Text("A picture I choose").tag(AppSettings.Background.picture)
                Text("None (plain dark)").tag(AppSettings.Background.none)
            }.pickerStyle(.radioGroup).labelsHidden()
            if store.s.background == .picture {
                Button("Choose Picture…") { model.choosePicture() }
            }
            Text(model.wallpaperNote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)

        case .calendar:
            calendarStep

        case .done:
            Text("All set").font(.largeTitle).bold()
            Stepper(value: $store.s.launchAfterMin, in: 1...600, step: store.s.launchAfterMin >= 30 ? 5 : 1) {
                Text("Show the dashboard after **\(store.s.launchAfterMin) minutes** with no mouse or keyboard.")
            }
            Text("It closes as soon as you touch the mouse or keyboard. After \(store.s.offAfterHours) hours with nobody around, the screen turns off.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Toggle("Open Wall Dashboard when I log in", isOn: Binding(get: { model.loginEnabled }, set: { model.setLogin($0) }))
            if !model.loginNote.isEmpty { Text(model.loginNote).font(.callout).foregroundStyle(.secondary) }
            GroupBox {
                VStack(alignment: .leading, spacing: 6) {
                    Label("Wall Dashboard lives in the menu bar: look for the TV icon.", systemImage: "tv")
                    Label("Settings, Edit Layout and Show Dashboard Now are all in that menu.", systemImage: "slider.horizontal.3")
                }.padding(6)
            }
        }
    }

    @ViewBuilder private var calendarStep: some View {
        Text("Google Calendar").font(.title).bold()
        Text("This adds a small private script to your Google account that shares the calendars you have ticked in Google Calendar (family and shared ones too) with this Mac only. It takes about 3 minutes.")
            .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)

        VStack(alignment: .leading, spacing: 10) {
            stepRow(1) {
                HStack {
                    Text("Copy the script:")
                    Button(copied ? "Copied ✓" : "Copy Script") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(Self.script(key: model.feedKey), forType: .string)
                        copied = true
                    }
                }
            }
            stepRow(2) {
                HStack {
                    Text("Open Google Apps Script:")
                    Button("Open script.new") { NSWorkspace.shared.open(URL(string: "https://script.new")!) }
                }
            }
            stepRow(3) { Text("Sign in with the Google account that has your calendars. Select all the sample code, **paste**, then click **Save** (the disk icon).") }
            stepRow(4) { Text("Click **Deploy > New deployment**. Click the gear next to “Select type” and choose **Web app**.") }
            stepRow(5) { Text("Set **Execute as: Me** and **Who has access: Anyone**, then click **Deploy**.") }
            stepRow(6) { Text("Click **Authorize access** and pick your account. If Google says it hasn't verified the app, click **Advanced > Go to … (unsafe)**, then **Allow**. (It's your own script.)") }
            stepRow(7) { Text("Copy the **Web app URL** (it ends in **/exec**), paste it here and click **Test**.") }
        }

        HStack {
            TextField("https://script.google.com/macros/s/…/exec", text: $model.feedURL).textFieldStyle(.roundedBorder)
            Button("Test") { model.testAndSaveCalendar() }.disabled(model.testing || model.feedURL.isEmpty)
            if model.testing { ProgressView().controlSize(.small) }
        }
        if !model.calendarNote.isEmpty {
            Text(model.calendarNote).foregroundStyle(model.calendarOK ? Color.green : Color.red)
                .fixedSize(horizontal: false, vertical: true)
        }
        Text("If the test says “bad key”, copy the script again and paste it over the old code, then Deploy > Manage deployments > edit (pencil) > Version: New version > Deploy.")
            .font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private func stepRow<V: View>(_ n: Int, @ViewBuilder _ v: () -> V) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(n)").font(.callout.bold()).frame(width: 22, height: 22)
                .background(Circle().fill(Color.accentColor.opacity(0.2)))
            v().fixedSize(horizontal: false, vertical: true)
        }
    }
}
