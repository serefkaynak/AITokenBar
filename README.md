# AI Token Bar

macOS menü çubuğunda AI token kullanımını gösteren native SwiftUI uygulaması.

**[⬇ AITokenBar.dmg indir](https://github.com/serefkaynak/AITokenBar/releases/latest/download/AITokenBar.dmg)** — Apple Silicon, macOS 14+. DMG'yi aç, uygulamayı Applications'a sürükle; ilk açılışta sağ tık → Aç gerekebilir (uygulama Apple onaylı değil).

**Kaynaklar:** Claude Code (yerel loglar) · Anthropic Admin API · OpenAI Admin API · Cursor

## Gereksinimler
- macOS 14 (Sonoma) veya üstü
- Xcode Command Line Tools (`xcode-select --install`), Swift 5.9+

## Kurulum
```bash
cd AITokenBar
./scripts/build-app.sh            # dist/AITokenBar.app
./scripts/make-dmg.sh             # dist/AITokenBar.dmg (uygulamayı da derler)
open dist/AITokenBar.app          # veya: cp -R dist/AITokenBar.app /Applications/
```
Xcode kurulu değilse (yalnızca Command Line Tools) düz `swift build` çalışmaz; betikler bunu kendisi halleder. Elle derlemek için:
`SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX26.sdk swift build --build-system native`
Geliştirme sırasında: `swift run` (ya da `open Package.swift` ile Xcode'da aç → Run).

## Kullanım
- Menü çubuğunda iç içe iki halka ve iki yüzde görünür: dış halka Claude planının 5 saatlik limiti, iç halka haftalık limiti (`%5saat · %hafta`) — Claude Code'daki `/usage` ile aynı veri.
- Tıklayınca: aynı iki halkanın büyüğü, 5 Saat ve Hafta için yüzde + sıfırlanmaya kalan süre, son 7 günün token çubukları ve bugünkü token toplamı.
- **Dil** (Ayarlar): Sistem / Türkçe / English / Español / Français / Deutsch / 中文. "Sistem" macOS'un tercih ettiği dillerden desteklenen ilkine uyar (yoksa İngilizce). Değişiklik anında uygulanır, yeniden başlatma gerekmez.
- **Ayarlar**: plan limitlerini aç/kapat, kaynakları aç/kapat, API anahtarlarını gir (Keychain'de saklanır), yenileme aralığı, girişte başlatma.
- **Otomatik başlatma** (Ayarlar, varsayılan kapalı): 5 saatlik süre dolunca `claude -p` ile kısa bir mesaj gönderip yeni 5 saatlik pencereyi başlatır. Aynı yerde mesaj metni ve elle denemek için "Şimdi gönder" var. En fazla 15 dakikada bir dener; Mac uyurken çalışmaz.
- **Güncelleme** (Ayarlar): uygulama açılışta ve 6 saatte bir GitHub'daki son sürüme bakar. Yeni sürüm varsa Ayarlar'da ve açılır pencerede "Güncelle" çıkar; tek tıkla indirir, kendini değiştirir ve yeniden açılır. "Güncellemeleri otomatik yükle" açıksa bunu sormadan yapar (varsayılan kapalı). Güncellemeden sonra macOS Keychain iznini yeniden sorabilir.

## Kaynak detayları
| Kaynak | Veri | Kimlik |
|---|---|---|
| Claude plan limitleri | `GET api.anthropic.com/api/oauth/usage` (resmi değil) | Claude Code'un Keychain'deki oturumu; macOS ilk okumada izin ister |
| Claude Code | `~/.claude/projects/**/*.jsonl` (+ `~/.config/claude/projects`, `CLAUDE_CONFIG_DIR`) | Yok |
| Anthropic | `GET /v1/organizations/usage_report/messages` | Admin key (`sk-ant-admin…`) |
| OpenAI | `GET /v1/organization/usage/completions` + `/v1/organization/costs` | Admin key |
| Cursor | `GET cursor.com/api/dashboard/export-usage-events-csv?strategy=tokens` | Yerel Cursor oturumu otomatik, ya da `WorkosCursorSessionToken` çerezi |

## Notlar
- **Claude Code maliyeti tahminidir** — `Core/Utilities.swift` içindeki `Pricing.table`'dan hesaplanır. Fiyatlar değişirse orayı güncelle.
- Anthropic Admin API sadece organizasyon hesaplarında var; Anthropic tarafı maliyet değil token gösterir.
- Claude Code'u API anahtarıyla kullanıyorsan aynı tokenlar hem "Claude Code" hem "Anthropic API" altında görünür → toplamda çift sayılır. Birini kapatabilirsin.
- API kaynakları günlük UTC bucket döner; "Bugün" yerel saate göre yaklaşık hesaplanır.
- Cursor uç noktası **resmi değil**, haber verilmeden değişebilir. Sütunlar isimle eşleniyor.
- Uygulama sandbox'sız (yerel dosya okumak için). Ad-hoc imzalı olduğundan her yeniden derlemeden sonra macOS Keychain erişimi için bir kez izin isteyebilir.

## Yapı
```
Sources/AITokenBar/
  AITokenBarApp.swift          MenuBarExtra + ayarlar penceresi
  Core/Models.swift            ProviderID, TokenBreakdown, UsageProvider protokolü
  Core/UsageStore.swift        Yenileme, zamanlayıcı, toplamlar
  Core/Localization.swift      Dil seçimi ve `L("tr", "en", es:, fr:, de:, zh:)` çeviri yardımcısı
  Core/Utilities.swift         Format, tarih, HTTP, Keychain, CSV, fiyat tablosu
  Providers/                   Her kaynak için bir UsageProvider
  Views/                       Popover ve ayarlar
```
Yeni kaynak eklemek: `ProviderID`'ye case ekle, `UsageProvider`'ı uygulayan bir struct yaz, `UsageStore.providers`'a kaydet.
