import SwiftUI
import ServiceManagement

struct SettingsView: View {
    @EnvironmentObject var store: UsageStore
    @AppStorage("refreshMinutes") private var refreshMinutes = 5
    @AppStorage(PlanLimits.enabledKey) private var planEnabled = true
    @AppStorage(Updater.autoKey) private var autoUpdate = false
    @ObservedObject private var updater = Updater.shared
    @AppStorage(WindowStarter.enabledKey) private var autoStart = false
    @AppStorage(WindowStarter.messageKey) private var autoStartMessage = WindowStarter.defaultMessage
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        Form {
            Section("Genel") {
                Picker("Yenileme aralığı", selection: $refreshMinutes) {
                    Text("1 dakika").tag(1)
                    Text("5 dakika").tag(5)
                    Text("15 dakika").tag(15)
                    Text("30 dakika").tag(30)
                }
                .onChange(of: refreshMinutes) { _, _ in store.scheduleTimer() }

                Toggle("Girişte otomatik başlat", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, on in
                        do {
                            if on { try SMAppService.mainApp.register() }
                            else { try SMAppService.mainApp.unregister() }
                        } catch {
                            launchAtLogin = SMAppService.mainApp.status == .enabled
                        }
                    }
            }

            Section("Güncelleme") {
                Toggle("Güncellemeleri otomatik yükle", isOn: $autoUpdate)
                    .onChange(of: autoUpdate) { _, on in if on { Task { await updater.check() } } }
                HStack {
                    if let v = updater.available {
                        Button("Güncelle (\(v))") { Task { await updater.install() } }
                            .disabled(updater.isWorking)
                    } else {
                        Button("Şimdi denetle") { Task { await updater.check(manual: true) } }
                            .disabled(updater.isWorking)
                    }
                    Text(updater.status ?? "Sürüm \(updater.current)")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
            }

            Section("Claude plan limitleri") {
                Toggle("Etkin", isOn: $planEnabled)
                    .onChange(of: planEnabled) { _, _ in Task { await store.refresh() } }
                Text("Menü çubuğundaki halkaların kaynağı: 5 saatlik ve haftalık limitin yüzde kaçı kullanıldı. Claude Code'un Keychain'deki oturumu okunur (macOS izin ister) ve yalnızca api.anthropic.com'a gönderilir. Resmi olmayan uç nokta, bozulabilir.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let err = store.planError {
                    Text(err).font(.caption).foregroundStyle(.secondary)
                }
            }

            Section("5 saatlik pencereyi otomatik başlat") {
                Toggle("Süre dolunca yeni pencereyi başlat", isOn: $autoStart)
                    .onChange(of: autoStart) { _, _ in store.scheduleAutoStart() }
                    .disabled(!planEnabled)
                TextField("Gönderilecek mesaj", text: $autoStartMessage)
                HStack {
                    Button(store.isStartingWindow ? "Gönderiliyor…" : "Şimdi gönder") {
                        Task { await store.startWindow() }
                    }
                    .disabled(store.isStartingWindow)
                    if let status = store.autoStartStatus {
                        Text(status).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
                Text("5 saatlik süre dolduğunda Claude Code'a (claude -p, Haiku modeli) bu kısa mesaj gönderilir; böylece yeni 5 saat hemen saymaya başlar. Her mesaj limitinden çok az bir pay harcar. Mac uyurken gönderilemez; uyanınca gönderilir. Plan limitleri açık olmalı.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            ForEach(ProviderID.allCases) { id in
                ProviderSettingsSection(id: id)
            }
        }
        .formStyle(.grouped)
        .frame(width: 460, height: 620)
    }
}

struct ProviderSettingsSection: View {
    let id: ProviderID
    @EnvironmentObject var store: UsageStore
    @AppStorage private var enabled: Bool
    @State private var secret = ""
    @State private var saved = false

    init(id: ProviderID) {
        self.id = id
        _enabled = AppStorage(wrappedValue: id == .claudeCode, "enabled.\(id.rawValue)")
    }

    var body: some View {
        Section {
            Toggle("Etkin", isOn: $enabled)
                .onChange(of: enabled) { _, _ in Task { await store.refresh() } }

            if id.needsSecret {
                SecureField(id.secretLabel, text: $secret)
                    .onChange(of: secret) { _, _ in saved = false }
                HStack {
                    Button("Kaydet") {
                        Keychain.set(secret.trimmingCharacters(in: .whitespacesAndNewlines), for: id.rawValue)
                        saved = true
                        Task { await store.refresh() }
                    }
                    if saved {
                        Text("Kaydedildi").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }

            Text(id.hint)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if let err = store.snapshots[id]?.error {
                Text(err).font(.caption).foregroundStyle(.secondary)
            }
        } header: {
            Text(id.displayName)
        }
        .onAppear { secret = Keychain.get(id.rawValue) ?? "" }
    }
}
