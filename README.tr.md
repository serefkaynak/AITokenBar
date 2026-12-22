<img src="Support/icon.png" width="96" align="right" alt="AI Token Bar ikonu">

# AI Token Bar

macOS menü çubuğunda AI token kullanımını gösteren native SwiftUI uygulaması. · [English](README.md)

**[⬇ AITokenBar.dmg indir](https://github.com/serefkaynak/AITokenBar/releases/latest/download/AITokenBar.dmg)** — Apple Silicon ve Intel, macOS 14+. DMG'yi aç, uygulamayı Applications'a sürükle; uygulama Developer ID ile imzalı ve Apple onaylı (notarized), uyarısız açılır.

Ya da [Homebrew](https://brew.sh) ile:

```sh
brew tap serefkaynak/aitokenbar https://github.com/serefkaynak/AITokenBar
brew trust --cask serefkaynak/aitokenbar/aitokenbar   # yeni Homebrew sürümleri üçüncü taraf tap için bunu ister
brew install --cask aitokenbar
```

[Web sitesi](https://serefkaynak.github.io/AITokenBar/) · [Sürümler](https://github.com/serefkaynak/AITokenBar/releases)

<p align="center">
  <img src="Support/screenshots/menubar-en.png" width="150" alt="Menü çubuğundaki halkalar ve iki yüzde"><br>
  <img src="Support/screenshots/menubar-states-en.png" width="460" alt="İkonun durumları: normal, %80 uyarısı, %95, limit doldu, sıfırlanma parıltısı, hata rozeti, süren iş"><br><br>
  <img src="Support/screenshots/popover-en.png" width="280" alt="Açılır pencere: Claude limitleri, haftalık kullanım ve kaynaklar">
  &nbsp;&nbsp;
  <img src="Support/screenshots/popover-multi-en.png" width="280" alt="Açılır pencere: Claude ve ChatGPT limitleri birlikte üstte">
  <br><br>
  <img src="Support/screenshots/settings-en.png" width="460" alt="Ayarlar penceresi">
</p>
<p align="center"><img src="Support/screenshots/history-en.png" width="460" alt="Geçmiş penceresi: günlük kullanım, kaynak, model ve proje dökümü"></p>
<p align="center"><sub>Üstte menü çubuğu ikonu ve durumları (normal, %80 uyarısı, %95, limit doldu, sıfırlanma, hata rozeti, süren iş). Solda varsayılan görünüm, sağda Claude ve ChatGPT birlikte üstte; altta Ayarlar. Görsellerdeki sayılar örnek veridir; <code>scripts/make-screenshots.sh</code> ile yeniden üretilir.</sub></p>

**Kaynaklar:** Claude Code · ChatGPT (Codex CLI + canlı plan limitleri) · GitHub Copilot · OpenRouter · Ollama · Gemini CLI · Qwen Code · OpenCode · DeepSeek (bakiye) · Anthropic Admin API · OpenAI Admin API · Cursor

## Gereksinimler
- macOS 14 (Sonoma) veya üstü
- Xcode Command Line Tools (`xcode-select --install`), Swift 5.9+

## Kurulum
```bash
cd AITokenBar
./scripts/build-app.sh            # dist/AITokenBar.app
./scripts/make-dmg.sh             # dist/AITokenBar.dmg (uygulamayı da derler)
./scripts/test.sh                 # birim testleri
./scripts/make-icon.sh            # ikonu yeniden üret (Support/AppIcon.icns)
open dist/AITokenBar.app          # veya: cp -R dist/AITokenBar.app /Applications/
```
Xcode kurulu değilse (yalnızca Command Line Tools) düz `swift build` çalışmaz; betikler bunu kendisi halleder. Elle derlemek için:
`SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX26.sdk swift build --build-system native`
Geliştirme sırasında: `swift run` (ya da `open Package.swift` ile Xcode'da aç → Run).

## Kullanım
- Menü çubuğunda iç içe iki halka ve iki yüzde görünür: iç halka Claude planının 5 saatlik limiti, dış halka haftalık limiti (`%5saat · %hafta`) — Claude Code'daki `/usage` ile aynı veri.
- Tıklayınca: aynı iki halkanın büyüğü, 5 Saat ve Hafta için yüzde + sıfırlanmaya kalan süre, son 7 günün token çubukları ve bugünkü token toplamı (maliyet biliniyorsa yanında).
- **Renkli, hareketli halkalar**: açılır penceredeki halkalar ikonun renk geçişini taşır ve yavaşça döner. Ayarlar → Genel'den kapatılınca tek renk ve hareketsiz olur; macOS'ta "Hareketi azalt" açıksa zaten döndürülmez.
- **Renkli menü çubuğu ikonu**: menü çubuğundaki halkalar da renkli. Ayarlar → Genel → "Menü çubuğu ikonu" ile tek renge ya da sürekli dönen renklere (üç ekranlı bir Mac'te yaklaşık %4 işlemci) çevrilebilir.
- **İkon yalnızca bir şey olduğunda hareket eder** (Ayarlar → Genel → "Menü çubuğu animasyonları"; her birinin önizleme düğmesi var): yüzde değişince sayılar da canlanır: değişen sayının arkasında renkli bir şerit belirir, rakamlar sayaç gibi eski değerden yenisine döner, halka boşalır ve çevresinde tur atan bir ışıkla baştan dolar, sonra sayı ve ikon zıplar; %80, %95 ve %100'de aynısı turuncu ya da kırmızı oynar ve halka o renkte kalır; limit sıfırlanınca rakamlar yeşil şerit içinde aşağı döner, yay geri sarılır ve parıltı çıkar (her pencere için bir kez, sıfırlanma saati gerçekten geçtiyse); elle yenileme, pencere başlatma ve güncelleme kurulumu sırasında dönen bir ışık görünür (en çok 5 saniye); çalışırken art arda iki kez okunamayan kaynak ikonu sarsar. Dikkat isteyen bir durum sürdükçe köşede küçük bir rozet durur: kırmızı = çalışan bir kaynak bozuldu, turuncu = servis sorunu, mavi = yeni sürüm. Ne olduğu açılır pencerede aynı renkli noktanın yanında yazar. Değişen bir şey yoksa ikon kıpırdamaz. Varsayılan kapalı: AI aracı çalışırken halkada 15 saniyede bir tur atan ışık, durunca yeşil onay dairesi, model kuralları modeli değiştirince dönüş. Animasyonlar fark edilsin diye tasarlandı: varsayılan ayarda her biri yaklaşık iki-beş saniye sürer ve vurgusu tekrar eder; "Tekrar sayısı" (1×, 2×, 3×) ile kısaltılıp uzatılabilir, "Görünüm" ile Belirgin (varsayılan) ve yalnızca halkaların oynadığı Sade (yay kayar, halka nabız atar) arasında seçim yapılır. Ekran uyurken, düşük güç modunda ve macOS'ta "Hareketi azalt" açıkken hiçbiri oynamaz — renk ve rozet yine doğru durumu gösterir.
- **ChatGPT plan limitleri**: Codex CLI'ı ChatGPT hesabınla kullanıyorsan ChatGPT limitlerin (5 saat, hafta ya da planına göre ay) kendi satırında görünür; "ChatGPT (plan limitleri)" kaynağı açıksa canlı sorulur, kapalıysa son Codex oturumunun kaydından okunur.
- **Üstte gösterilecek kaynağı sen seçersin**: Ayarlar'da her limit kaynağının (Claude, ChatGPT, Copilot) altında "Açılır pencerede en üstte göster" anahtarı var. Seçili kaynaklar halkalarıyla en üstte durur, seçili olmayanların limiti aşağıdaki kaynak listesinde kendi satırında kalır; menü çubuğundaki halkalar üstteki ilk kaynağı gösterir. Varsayılan: Claude.
- **Sorunu tek tıkla çöz**: bir kaynak veri veremiyorsa hatanın yanında turuncu ünlem düğmesi çıkar. Komut satırı araçlarında (Claude Code, Codex, Gemini CLI, Qwen Code) aracı Terminal'de açar; kurulu değilse kurulum komutunu gösterip sorar, yalnızca onay verirsen kurar ve ardından aracı açar. Cursor'da uygulamayı, API anahtarı isteyenlerde anahtar sayfasını açar. Ardından o kaynak veri verene kadar (en çok 15 dakika) yarım dakikada bir kendiliğinden yeniden denenir.
- **Geçmiş penceresi** (açılır pencerede "Geçmiş"): 7, 30, 90 günlük ya da 1 yıllık günlük kullanım grafiği (token ya da tahmini maliyet), kaynak / model / proje dökümü ve limitlerin son 7 gündeki seyri: kaç kez %95'i geçtin, en yoğun saatin hangisi.
- **Tahmini maliyet, bütün kaynaklarda**: kaynak maliyet bildirmiyorsa model fiyatından hesaplanır. Güncel fiyatlar herkese açık bir listeden (GitHub'daki LiteLLM fiyat dosyası) birkaç günde bir indirilir; Ayarlar'dan kapatılabilir. Abonelikle kullanımda bu gerçek fatura değil, API karşılığıdır. Qwen Code yerel bir sunucuya bağlıysa maliyet 0 sayılır.
- **Bildirimler bütün limitler için**: Claude'un yanında ChatGPT ve Copilot limitleri de %80 / %95'te ve sıfırlanınca bildirir; DeepSeek ve OpenRouter bakiyesi seçtiğin tutarın altına inince uyarır.
- **Bütçe** (Ayarlar → Bildirimler ve bütçe): günlük ve aylık dolar sınırı. Açılır pencerede ne kadarının harcandığı görünür, %80 ve %100'de bildirim gelir, Geçmiş'teki maliyet grafiğinde günlük bütçe çizgisi çıkar. Tahmini maliyetle kıyaslanır.
- **Claude Code model kuralları** (Ayarlar → Kaynaklar, varsayılan kapalı): 5 saatlik (ya da haftalık) limitin doluluğuna göre Claude Code'un modelini ve eforunu seçen tablo; örneğin %60'a kadar `fable · high`, sonrası `opus · low`. Yeni oturumlar kendiliğinden geçer (uygulama yedek aldıktan sonra `~/.claude/settings.json` içindeki `model` ve `effortLevel` değerlerini günceller); Claude Code çalışan oturumun modelini dışarıdan değiştirtmediği için açık oturumlara `/model` ve `/effort` yazmaları için oturumun içinde bir kez hatırlatma gösterilir. Deneysel bir seçenek bu iki komutu iTerm2'de çalışan Claude Code oturumlarına senin yerine yazar; yalnızca oturum boştayken ve giriş satırı boşken.
- **Mac'i uyanık tut** (Ayarlar → Genel, varsayılan kapalı): `caffeinate` gibi, uygulama çalışırken Mac boşta kalınca uyumaz; uzun süren AI komut satırı işleri yarıda kalmaz. İstersen ekranı da açık tutar. **Yalnızca AI çalışırken** seçeneği de var: uygulama AI komut satırı araçlarının (Claude Code, Codex, Gemini, Qwen, Copilot, Ollama) işlemci kullanımını izler, biri çalışırken Mac'i uyanık tutar, hepsi boşa düştükten 2 dakika sonra yeniden uyumasına izin verir. Etkinken açılır pencerede fincan ikonu görünür. Ayrı bir anahtar, **Kapak kapalıyken de uyanık kal**, dizüstünü kapak kapalıyken de çalışır tutar: yönetici parolasını sorar ve bir sistem ayarını (`pmset disablesleep`) değiştirir; uygulama kapansa da sen oradan kapatana kadar açık kalır.
- **Genel klavye kısayolu** (Ayarlar → Genel, varsayılan kapalı): aynı içeriği menü çubuğu öğesinin altında bir panelde açıp kapatır; dışına tıklayınca ya da Esc ile kapanır.
- **Tükenme tahmini**: şimdiki hızla limit sıfırlanmadan dolacaksa satırın altında "Bu hızla tükenir: 14:20" yazar. Dolmayacaksa hiçbir şey göstermez.
- **Tempo işareti ve menü çubuğunda kalan süre** (Ayarlar → Genel, ikisi de varsayılan kapalı): her halkada sürenin ne kadarının geçtiğini gösteren küçük bir çentik çıkar; renkli yay çentiğin ilerisindeyse limit sıfırlanmadan dolacak hızda kullanıyorsun demektir. Menü çubuğunda yüzdelerin yanına 5 saatlik limitin sıfırlanmasına kalan süre de yazılabilir ("2:14").
- **Menü çubuğu içeriği** (Ayarlar → Genel): iki limit (varsayılan), yalnızca ilki, yalnızca ikincisi ya da yalnızca halkalar. Veri eskiyse (üç yenileme kaçmışsa, en az 15 dakika) sayılar soluk çizilir; Mac uykudan uyanınca uygulama hemen yeniler.
- **Ek kullanım**: Claude hesabında ek kullanım açıksa yüzdesi limitlerin altında küçük bir satır olarak görünür.
- **Modele özel haftalık limitler** (ör. Opus): hesabında varsa 5 Saat ve Hafta'nın altında küçük satırlar olarak görünür.
- **30 günden uzun geçmiş:** Claude Code oturum dosyalarını varsayılan olarak 30 gün sonra siler; yalnızca o dosyaları okuyan bir uygulama daha fazlasını gösteremez. AI Token Bar günlük toplamları (gün, kaynak, model, proje adı ve token sayıları; mesaj içeriği yok) `~/Library/Application Support/AITokenBar/usage-history.json` dosyasında 400 gün saklar. 90 günlük ve 1 yıllık görünümler bu sürümü kurduğun günden itibaren dolar.
- **Durum satırı köprüsü** (Ayarlar → Kaynaklar, varsayılan kapalı): Claude limitlerini almanın, Keychain'e ve oturum belirtecine dokunmayan ve ağ isteği yapmayan ikinci yolu. Claude Code her yanıttan sonra 5 saatlik ve haftalık yüzdeyi [durum satırı](https://code.claude.com/docs/en/statusline) komutuna verir; köprü kuruluyken o komut bu uygulamadır: sayıları kaydeder ve değiştikleri anda gösterir. Kendi durum satırın varsa aynen çalışmaya devam eder; limitler istenirse sonuna eklenir ("5 Saat %42 · Hafta %63"). "Köprüyü kaldır" `settings.json` girdini geri koyar.
- **Yinelenmeyen Keychain uyarısı** (Ayarlar → Kaynaklar → "Oturumu Claude Code'un kendi aracıyla oku", varsayılan açık): Claude Code oturumunu her yenilediğinde Keychain kaydını yeniden yazar; bu, başka uygulamalara verdiğin "Her Zaman İzin Ver" iznini siler ve macOS parola penceresi birkaç saatte bir geri gelirdi. Bu yüzden kayıt, Claude Code'un da kullandığı macOS `security` aracıyla okunur ve pencere çıkmaz. Seçeneği kapatırsan kayıt doğrudan okunur ve macOS izin ister; o durumda da pencere seyrek tutulur: oturum bir kez okunup bellekte tutulur, Keychain yalnızca Claude Code oturumunu yeniledikten sonra yeniden okunur ve reddettiğin pencere sen Yenile'ye basana kadar bir daha çıkmaz.
- **Plan karşılığı** (Ayarlar → Bildirimler ve bütçe → "Claude plan ücreti"): aylık ödediğin tutarı gir; açılır pencere bu ayki Claude Code kullanımının API fiyatıyla karşılığını ve plan ücretinin kaç katı olduğunu gösterir. "≈" ile başlayan tutarların üstünde durunca tahminin ne anlama geldiği yazar.
- **Güncel model**: açılır pencerede her kaynağın adının yanında o kaynakta şu an kullandığın model yazar (son 24 saatin en yeni kaydı).
- **Ayrıntılar**: "Bugün" satırına tıklayınca girdi / çıktı / önbellek dökümü, bugünün en çok kullanılan modelleri ve ay toplamı açılır.
- **Bildirimler** (Ayarlar, varsayılan açık): 5 saatlik ya da haftalık limit %80 ve %95'e ulaşınca, ayrıca uyarı verilmiş bir limit sıfırlanınca macOS bildirimi gelir; şimdiki hızla bir limit 1 saat içinde dolacaksa ve ilgili bir servis sorunu başlayıp bitince de (her biri kapatılabilir). Ayarlar'da deneme bildirimi düğmesi var.
- **Servis kesintileri** (Ayarlar → Genel, varsayılan açık): Claude ya da OpenAI durum sayfası Claude Code, Codex ya da API'ler için bir sorun bildiriyorsa (başka ürünlerdeki olaylar sayılmaz) ikonda turuncu nokta, açılır pencerede bir satır çıkar. Varsayılan olarak 5 dakikada bir (Ayarlar → Genel → "Durum kontrol aralığı": 1–30 dakika), kimlik bilgisi gönderilmeden sorulur.
- **Dil** (Ayarlar): Sistem / Türkçe / English / Español / Français / Deutsch / 中文. "Sistem" macOS'un tercih ettiği dillerden desteklenen ilkine uyar (yoksa İngilizce). İlk kurulumda İngilizce gelir. Değişiklik anında uygulanır, yeniden başlatma gerekmez.
- **Ayarlar**: plan limitlerini aç/kapat, kaynakları aç/kapat, API anahtarlarını gir (Keychain'de saklanır), yenileme aralığı, girişte başlatma.
- **Otomatik başlatma** (Ayarlar, varsayılan kapalı): 5 saatlik süre dolunca `claude -p` ile kısa bir mesaj gönderip yeni 5 saatlik pencereyi başlatır. Aynı yerde mesaj metni ve elle denemek için "Şimdi gönder" var. En fazla 15 dakikada bir dener; Mac uyurken çalışmaz.
- **Güncelleme** (Ayarlar): uygulama açılışta ve 6 saatte bir GitHub'daki son sürüme bakar. Yeni sürüm varsa Ayarlar'da ve açılır pencerede "Güncelle" çıkar; tek tıkla indirir, kendini değiştirir ve yeniden açılır. "Güncellemeleri otomatik yükle" açıksa bunu sormadan yapar (varsayılan kapalı). 1.18'den itibaren uygulama sabit bir Developer ID ile imzalı; macOS Keychain iznini bir kez sorar ("Her Zaman İzin Ver" de), sonraki güncellemelerde yeniden sormaz.

## Kaynak detayları
| Kaynak | Veri | Kimlik |
|---|---|---|
| Claude plan limitleri | `GET api.anthropic.com/api/oauth/usage` (resmi değil) | Claude Code'un Keychain'deki oturumu, macOS `security` aracıyla okunur (pencere çıkmaz); seçeneği kapatırsan doğrudan okunur ve macOS izin ister |
| Claude plan limitleri (durum satırı köprüsü) | Claude Code'un durum satırı komutuna verdiği JSON'daki `rate_limits` (belgeli); 5 saatlik ve haftalık limit | Yok |
| Claude Code | `~/.claude/projects/**/*.jsonl` (+ `~/.config/claude/projects`, `CLAUDE_CONFIG_DIR`) | Yok |
| Codex CLI | `~/.codex/sessions/**/*.jsonl` + `~/.codex/archived_sessions` (`CODEX_HOME`); yalnızca token, maliyet yok | Yok |
| ChatGPT (plan limitleri) | `GET chatgpt.com/backend-api/wham/usage` (resmi değil); 5 saatlik ve haftalık limit | Codex CLI'ın `~/.codex/auth.json` oturumu |
| GitHub Copilot | `GET api.github.com/copilot_internal/user` (resmi değil); aylık premium istek kotası | Editör eklentisinin `~/.config/github-copilot` oturumu |
| OpenRouter | `GET openrouter.ai/api/v1/key` (ve okunabiliyorsa `/credits`); kalan kredi, bugünkü harcama | API anahtarı |
| Ollama | `127.0.0.1:11434/api/tags` ve `/api/ps`; kurulu ve çalışan modeller (token yok) | Yok |
| Model fiyatları | `raw.githubusercontent.com/BerriAI/litellm/…/model_prices_and_context_window.json`; yalnızca dosya indirilir | Yok |
| Gemini CLI | `~/.gemini/tmp/<proje>/chats/` altındaki oturum günlükleri (alt ajanlar dahil); yalnızca token | Yok |
| Qwen Code | `~/.qwen/projects/<proje>/chats/*.jsonl`; yalnızca token | Yok |
| OpenCode | `~/.local/share/opencode/opencode.db` (`XDG_DATA_HOME`), salt okunur açılır; token ve OpenCode'un hesapladığı maliyet | Yok |
| DeepSeek | `GET api.deepseek.com/user/balance`; yalnızca hesap bakiyesi (DeepSeek token kullanımını sorgulatmıyor) | API anahtarı |
| Servis durumu | `status.claude.com` ve `status.openai.com` (`/api/v2/status.json`) | Yok |
| Anthropic | `GET /v1/organizations/usage_report/messages` | Admin key (`sk-ant-admin…`) |
| OpenAI | `GET /v1/organization/usage/completions` + `/v1/organization/costs` | Admin key |
| Cursor | `GET cursor.com/api/dashboard/export-usage-events-csv?strategy=tokens` | Yerel Cursor oturumu otomatik, ya da `WorkosCursorSessionToken` çerezi |

## Notlar
- **Sohbet uygulamalarının kullanımı okunamaz.** chatgpt.com, gemini.google.com, chat.deepseek.com ve chat.qwen.ai kullanım verisini dışarıya açmıyor; uygulama bu servisleri yalnızca komut satırı araçlarının (Codex CLI, Gemini CLI, Qwen Code) yerel kayıtlarından ve API'lerinden görebilir. Antigravity kullanımı da okunamıyor.
- **Copilot canlı limiti geçerli bir oturumla denenmedi**; yanıt biçimi belgelenen alanlara göre yazıldı. ChatGPT ve Copilot varsayılan kapalıdır: Ayarlar'dan açılmadıkça bu oturum dosyaları okunmaz.
- **Gemini CLI okuyucusu, Gemini CLI 0.74'ün kaynak koduna göre yazıldı** (oturum günlüğü, yama ve yeniden yazma kayıtları, alt ajan dosyaları). Gerçek bir Gemini oturumunun dosyasıyla henüz denenmedi.
- **Durum satırı köprüsü yalnızca Claude Code kullanılırken güncellenir.** claude.ai, masaüstü uygulaması ya da başka bir bilgisayardaki kullanım, Claude Code'a yazdığın bir sonraki mesajla görünür. Modele özel haftalık limitler, ek kullanım ve 5 saatlik pencereyi otomatik başlatma köprüden gelmez; bunlar için limit kaynağını yeniden "Oturumla sorgula" yap. Köprü `~/.claude/settings.json` içindeki `statusLine` girdisini değiştirir (ilk değişiklikten önce yedek alınır); uygulamayı silmeden önce Ayarlar'dan köprüyü kaldır, yoksa Claude Code artık var olmayan bir komutu çağırmaya devam eder. Belgelenen biçimde örnek girdiyle denendi; canlı bir Claude Code oturumunda henüz denenmedi.
- **"Oturumu Claude Code'un kendi aracıyla oku" macOS izin penceresini atlar**, çünkü `security` aracının o kaydı okuma izni zaten vardır. 1.27'den beri varsayılan açıktır, çünkü pencere yoksa birkaç saatte bir geri geliyor; bu uygulama oturumu okumadan önce macOS'in sormasını istersen Ayarlar → Kaynaklar'dan kapat. İki durumda da belirteç aynı biçimde kullanılır (yalnızca `api.anthropic.com`'a gönderilir, hiçbir yere yazılmaz; uygulama çalışırken bellekte tutulur).
- **Anthropic'in koşulları, üçüncü taraf araçların Claude abonelik oturumlarıyla yapabileceklerini kısıtlıyor.** Varsayılan limit kaynağı Claude Code'un oturum belirtecini Mac'inde okur ve yalnızca kendi kullanım sayılarını Anthropic'e sormak için kullanır. Hiçbir aracın o belirtece dokunmasını istemiyorsan durum satırı köprüsünü kullan.
- **Uzun oturumlar artımlı okunur:** bir Claude Code kaydı büyüdüğünde yalnızca eklenen satırlar işlenir (100 MB'lık bir kaydı tek satır eklendikten sonra yeniden okumak yaklaşık bir saniyeden bir milisaniyeye indi).
- **OpenCode okuyucusu OpenCode 1.18'in veritabanıyla denendi.** JSON dosyası tutan eski sürümler okunmaz.
- **Plan limiti en fazla 3 dakikada bir sorulur.** Uç nokta sık sorulunca 429 (hız sınırı) döndürebiliyor; o durumda bekleme 5 dakikadan başlayıp 1 saate kadar katlanır, son başarılı değer ekranda kalır ve kaç dakika önceye ait olduğu yazılır. "Yenile" düğmesi 3 dakikayı beklemez ama hız sınırı beklemesini aşamaz.
- **Maliyet tahminidir** — indirilen fiyat listesinden, o yoksa `Core/Pricing.swift` içindeki yerleşik tablodan hesaplanır.
- Anthropic Admin API sadece organizasyon hesaplarında var; Anthropic tarafı maliyet değil token gösterir.
- Claude Code'u API anahtarıyla kullanıyorsan aynı tokenlar hem "Claude Code" hem "Anthropic API" altında görünür → toplamda çift sayılır. Birini kapatabilirsin.
- API kaynakları günlük UTC bucket döner; "Bugün" yerel saate göre yaklaşık hesaplanır.
- Cursor uç noktası **resmi değil**, haber verilmeden değişebilir. Sütunlar isimle eşleniyor.
- Uygulama sandbox'sız (yerel dosya okumak için). Yayınlanan uygulama Developer ID ile imzalıdır; kendi derlediğin, Developer ID'siz kopya ad-hoc imzalanır ve her yeniden derlemeden sonra macOS Keychain erişimi için yeniden izin isteyebilir.

## Yapı
```
Sources/AITokenBar/
  AITokenBarApp.swift          Menü çubuğu öğesi (NSStatusItem) + ayarlar penceresi
  Core/Models.swift            ProviderID, TokenBreakdown, UsageProvider protokolü
  Core/UsageStore.swift        Yenileme, zamanlayıcı, toplamlar
  Core/Limits.swift            Sorgu kısma, bildirim eşikleri, tükenme tahmini
  Core/Notifier.swift          macOS bildirimleri
  Core/ServiceStatus.swift     Durum sayfaları
  Core/Localization.swift      Dil seçimi ve `L("tr", "en", es:, fr:, de:, zh:)` çeviri yardımcısı
  Core/Pricing.swift           Model fiyatları ve maliyet tahmini
  Core/Budget.swift            Günlük / aylık bütçe eşikleri
  Core/Utilities.swift         Format, tarih, HTTP, Keychain, CSV
  Providers/                   Her kaynak için bir UsageProvider
  Views/                       Popover ve ayarlar
```
Yeni kaynak eklemek: `ProviderID`'ye case ekle, `UsageProvider`'ı uygulayan bir struct yaz, `UsageStore.providers`'a kaydet.

## Destek
AI Token Bar ücretsiz ve açık kaynak. İşine yarıyorsa [GitHub Sponsors üzerinden geliştirmesine destek olabilirsin](https://github.com/sponsors/serefkaynak).

## Lisans
[MIT](LICENSE)
