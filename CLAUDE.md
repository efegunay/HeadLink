# HeadLink – GeForce Now için iPhone ile head tracking

> Çalışma adı: HeadLink (değişebilir).
> Kullanıcıyla Türkçe konuş. Kod, isimlendirme ve yorumlar İngilizce olsun.
> Basit yapıyı tercih et: az dosya, az bağımlılık.
> Büyük mimari değişikliklerden önce benimle tartış, seçenekleri artı/eksileriyle sun.

## Mevcut kararlar (2026-11-16)
- **Çıkış:** sentetik mouse (CGEvent delta). Sanal gamepad kapsam dışı (macOS'te sanal gamepad sürücüsü yok, entitlement gerekiyor).
  GFN CGEvent'i yok sayarsa yalnızca `MouseOutput.swift` Karabiner VirtualHIDDevice ile değiştirilir.
- **Eşleme:** konum modu. Hedef = shape(açı − merkez) × kazanç, hedef yuvarlanıp gönderilmiş toplamla farkı yollanır (yuvarlama kayması yok).
  Hat: One Euro filtresi → ölü bölge → üstel eğri → kazanç. Roll kullanılmıyor.
- **Mac:** Swift Package. `HeadLinkCore` (kütüphane) + `headlink` CLI. Menü çubuğu uygulaması sonra aynı çekirdekle.
- **iPhone:** kendi ARKit uygulamamız `iOS/HeadLinkPhone` (SmoothTrack 700 TL olduğu için vazgeçildi, 2026-11-16).
  Aynı opentrack UDP formatını gönderir (port 4242, 6 LE double). `worldAlignment = .gravity` → yaw telefon yönünden bağımsız;
  yaw ilk kareye göre göreli ve ±180'e sarılır. Yüz kaybolunca paket gönderilmez (Mac son konumda kalır).
  Yaw/pitch işareti ters çıkarsa Mac config'inde `invert: true`.
- **Profiller:** yok; ayarlar tek `Settings` struct'ı / JSON dosyası.

## Yapı
```
Package.swift
Sources/HeadLinkCore/
  UDPReceiver.swift   // Pose + opentrack UDP listener (Network.framework)
  OneEuroFilter.swift
  Mapper.swift        // center, deadzone, curve, gain, integer delta
  MouseOutput.swift   // relative motion via Karabiner virtual HID pointing device (needs root)
  Hotkeys.swift       // Carbon global hotkeys (⌃⌥C recenter, ⌃⌥P pause)
  Settings.swift      // Codable tunables
  Engine.swift        // wires the pipeline on one serial queue
Sources/HeadLinkCore/Interpolator.swift // 250 Hz even output between packets
Sources/HeadLinkCore/AccelaFilter.swift // size-dependent smoothing (replaces sticky band)
Sources/HeadLinkCore/HIDButtons.swift   // HOTAS/joystick buttons (precision mode)
Sources/HeadLinkCore/Control.swift      // daemon <-> menu app control channel (localhost UDP JSON)
Sources/headlink/main.swift   // probe | run [--config] [--dry-run] [--trace] | daemon [--dry-run] | buttons | dump-config
Sources/headlink/Daemon.swift // LaunchDaemon mode
Sources/HeadLinkMenu/         // menu bar app (AppModel.swift, HeadLinkMenuApp.swift)
install.sh, uninstall.sh      // daemon + app + profiles install
Tests/HeadLinkCoreTests/      // Mapper unit tests (swift test)
Sources/VirtualHIDBridge/     // C API (vhid_start/move/stop) over Karabiner's C++ client
iOS/HeadLinkPhone.xcodeproj  // elle yazılmış, senkronize klasör formatı (objectVersion 77)
iOS/HeadLinkPhone/            // HeadLinkPhoneApp.swift (UI), FaceTracker.swift (ARKit + UDP)
Vendor/karabiner/include/     // Karabiner-DriverKit-VirtualHIDDevice v8.5.0 client + deps (header-only, C++23)
```
- Sanal HID: Karabiner-Elements kurulu olmalı (VirtualHIDDevice paketi 8.5.0, driver 1.8.0 — paket sürümü ile driver sürümünü karıştırma). vhidd soketi root-only → `sudo` ile çalıştır.
  Karabiner güncellenip sürücü sürümü değişirse Vendor başlıklarını aynı sürüme güncelle.

## Kullanım
- `swift build` → `.build/debug/headlink …`
- `headlink probe`: 5 sn sonra sağa-sola mouse süpürmesi gönderir. GFN kamerası dönüyorsa CGEvent yolu çalışıyor.
- `headlink run --dry-run`: mouse hareket ettirmeden gelen deltaları yazar (izin gerekmez).
- Mouse göndermek için `sudo` gerekir (Erişilebilirlik izni artık gerekmiyor).

## Durum / sıradaki adımlar
1. [x] `probe` ile GFN'in sentetik deltayı alıp almadığını test et.
   **Sonuç (2026-11-16): GFN CGEvent'i yok sayıyor** (A: delta-only HID tap, B: delta+cursor, C: session tap — hiçbiri kamerayı döndürmedi).
   GFN ham HID okuyor → çıkış gerçek/sanal HID cihazı olmalı. Seçenekler: Karabiner VirtualHIDDevice veya USB/BLE HID mikrodenetleyici.
   **Karabiner testi (2026-11-16): ÇALIŞIYOR.** Karabiner-Elements `mouse_key` kuralı (option + oklar) GFN'de kamerayı döndürdü
   → Karabiner VirtualHIDDevice pointing device GFN tarafından kabul ediliyor. Mikrodenetleyiciye gerek yok.
   Not: AULA-F75 klavyede Karabiner Devices › "Modify events" elle açılmalıydı (varsayılan kapalı).
   **HeadLink sanal HID çıkışı (2026-11-16): ÇALIŞIYOR.** `sudo headlink probe` GFN'de kamerayı döndürdü.
   750 count'luk süpürmede kamera tam merkeze dönmedi; muhtemel sebep oyunun bakış açısı sınırı (fazla delta kayboluyor).
   Doğrulama: `probe 200` gibi küçük değerle dene. Çalışırken çözüm: merkezleme kısayolu + makul kazanç.
   **Ölçüm (Nuclear Option):** yaw sınırı ≈ 650 count/yön. `Settings.Axis.limit` eklendi (hedef ±limit'e kırpılır).
   Ayar dosyası: `configs/nuclear-option.json` (yaw gain 22 → ~30° kafa dönüşünde sınıra ulaşır). Pitch sınırı henüz ölçülmedi.
2. [~] iPhone uygulamasıyla `run`: **uçtan uca ÇALIŞIYOR (2026-11-16, Nuclear Option).**
   HeadLinkPhone → UDP → `sudo headlink run --config configs/nuclear-option.json` → Karabiner sanal HID → GFN kamera.
   Yaw yönü doğru (sola = eksi). Dry-run'da gözlenen: durağan ±1-3 count titreme, nadir tek karelik ~100 count sıçrama (ARKit glitch?).
   Oyunda: yönler doğru, hız iyi; **titreme fazlaydı** (oyun içi smoothing gerekiyordu → gecikme).
   Çözüm (2026-11-16): `Axis.hysteresis` (count; bu kadar küçük hedef değişimleri gönderilmez) + daha düşük `filterMinCutoff`.
   Sentetik test (0.15° gürültü, `--trace`, port 4243): dururken hareketli kare 75/120 → 0/120; hızlı dönüş gecikmesi değişmedi,
   yavaş pan'da +~20 ms. Nuclear config: minCutoff 0.3, hysteresis 2. Oyunda doğrulanacak (oyun içi smoothing kapalı).
   Oyunda hâlâ titreme (dururken + hareket ederken). Gerçek iPhone trace'i (25 s) analizi:
   dururken gürültü küçük (0.1-0.3°); Wi-Fi düzenli (14-19 ms); asıl sorunlar: (a) 57 Hz paket vs 60/120 fps oyun
   → judder (hareket karelerinin ~%27'si sıfır), (b) yüz ~45-55°'de kayboluyor → 0.5-1 s boşluk → dönüşte tek karede ~200 count sıçrama.
   Çözüm: `Interpolator` (250 Hz timer, her paket hedefine bir paket aralığında sabit hızla gider; +~17 ms gecikme),
   boşluk >0.1 s → filtre reset + 0.25 s `gapGlide`. Gerçek trace replay: sıfır kare 128→1, düzensizlik 1.00→0.17, boşluk sıçraması 218→19.
   Ayrıca `Settings` decode düzeltildi: JSON'da eksik alanlar artık varsayılanı alır (önce optional'lar nil oluyordu).
   Test araçları scratchpad'de değil; tekrar gerekirse: `run --dry-run --trace` + UDP replay (port 4243).
   Oyunda hâlâ sarsıntı. Teşhis (oyun içi `--trace > trace.txt`, Ctrl+Alt+P testi): duraklatılınca titreme yok → kaynak bizim çıktı.
   Dururken baş mikro-salınımı (nefes/duruş, ~0.3-0.6°, özellikle pitch; ARKit pitch daha gürültülü) × kazanç → pitch 0-42 count salınım.
   Çözüm: `AxisOutput` yapışkan bant (`hysteresis` artık bu): baş durunca (0.25 s boyunca hedef bandın yarısı içinde) kilitlenir,
   bant aşılınca kilit açılır ve her count takip edilir. Nuclear: pitch gain 40→22, band yaw 8 / pitch 12.
   trace.txt replay: dururken hareketli kare 310→73/720, pitch 217→28 count; hareket sapması ~2-3 count.
   Oyunda "daha iyi ama daha smooth olabilir". Eklenenler: `releaseDecay` (kilit açılınca yakalama farkını paket başına
   bu oranla küçült → başlangıç dürtmesi yok) ve `outputSpan` (her hedefe en az bu sürede git; ana "smoothness" düğmesi).
   trace.txt replay (jerk/travel, ek gecikme): mevcut 0.388/0 ms; span 33 ms 0.303/+17 ms; **span 50 ms 0.272/+33 ms (Nuclear)**.
   Düşük filterBeta (0.01-0.03) jerk'i belirgin azaltmadı, gecikmeyi artırdı → 0.05'te kaldı.
   Oyunda daha iyi. Kullanıcı HOTAS (Thrustmaster T.Flight Hotas One) ile oynuyor, **bakarak kilitleniyor** → küçük hedefleri tutmak zordu.
   **Hassas mod (2026-11-16):** HOTAS düğmesi basılıyken baş hareketi `precisionFactor` (0.25) ile ölçeklenir, basıldığı andaki
   konum çapa olur (zıplama yok); yapışkan bant da aynı oranda küçülür. Bırakınca `gapGlide` ile tam eşlemeye kayar.
   `HIDButtons.swift` (IOHIDManager, joystick/gamepad, paylaşımlı — düğme oyunda atanmamış olmalı), `headlink buttons` ile numara bulunur.
   Config: `"precisionButton": {"device": "T.Flight", "button": N}`. Unit testler: `swift test` (Tests/HeadLinkCoreTests).
   Testlerin bulduğu hata düzeltildi: soft release sırasında kilitlenince 1 count eksik kalıyordu (kilitte offset sıfırlanıyor).
   Nuclear config: pitch normalde gain 22 / band 12 (kullanıcı normal seviyeyi istedi); hassas modda pitch `Axis.precisionFactor` 0.35
   (yaw global 0.25) — kullanıcı hassas modda pitch'i az buldu. precisionButton 6, recenterButton 3 (`recenterButton` = basınca merkezle).
   Kalan: oyunda doğrulama, pitch sınırı ölçümü, `targetBundleID`.
   Kısayollar Aula F75'te: Ctrl+Alt+C merkezle, Ctrl+Alt+P duraklat.
3. [~] **Menü çubuğu uygulaması (2026-11-16, seçenek A: LaunchDaemon + ince menü uygulaması).**
   - `headlink daemon`: root LaunchDaemon (`com.headlink.daemon`, binary `/Library/Application Support/HeadLink/headlink`,
     log `/Library/Logs/HeadLink.log`, son profil `.../current.json`). Karabiner hazır değilse 5 sn'de bir yeniden dener.
   - Kontrol kanalı `Control.swift`: 127.0.0.1:4244 UDP JSON (status/recenter/pause/precise/active/load). Profil JSON'u
     *metin olarak* gönderilir (root daemon TCC yüzünden ~/Documents okuyamaz).
   - `HeadLinkMenu` (SwiftUI MenuBarExtra, SPM executable → install.sh `.app` paketler, ad-hoc imza): kısayollar, HOTAS
     düğmeleri, `targetBundleID` ön plan kontrolü (`active`), profiller `~/Library/Application Support/HeadLink/profiles`.
   - `install.sh` / `uninstall.sh`. `allowedSender` ayarı: başka IP'den gelen poz paketleri reddedilir (Nuclear: 192.168.1.115).
   - Daemon `--dry-run` ile root'suz test edildi (python ile kontrol komutları): hepsi çalışıyor.
   - **Kuruldu ve hata bulundu (2026-11-16):** birkaç dakika sonra daemon kontrol komutlarına cevap vermez oldu → HOTAS
     hassas mod "kayboldu". `sudo sample` + unified log: `nw_listener_inbox_accept_udp socket() failed [24: Too many open files]`.
     Sebep: ControlServer her istek akışını (her biri bir fd) açık bırakıyordu, app 2 Hz yokluyor, launchd varsayılan 256 fd.
     Düzeltme: cevaptan sonra akışı kapat; UDPReceiver yeni gönderici gelince eski akışları kapatır; plist NumberOfFiles 1024.
     Doğrulama: `ulimit -n 64` ile 3000 istek, 0 hata. Ders: daemon testlerini düşük fd limitiyle yap.
     Test için `HEADLINK_CONTROL_PORT` ortam değişkeni (kurulu daemon ile çakışmasın diye).
   - `pauseButton` eklendi (basınca duraklat/devam). Nuclear: düğme 4.
   - Kullanıcı ölü bölgeyi fazla buldu → Nuclear: band yaw 8→5, pitch 12→8; deadzone 0.5→0.3 (titreme biraz artabilir).
   - "Mikro hareketlerin kaybolması kilitlenmeyi zorlaştırıyor": istemsiz salınım ile bilinçli mikro düzeltme aynı
     genlik/frekansta → bant ikisini ayıramaz. Karar: **hassas modda bant yok** (p zaten salınımı küçültüyor),
     normal modda bant var. Akış: kafayla yaklaş → düğme 6 basılı → mikro düzeltme ile kilitlen.
   - **Accela benzeri filtre (2026-11-16), iki modda da:** `AccelaFilter.swift` — çıktı girdiyi, aradaki farka bağlı
     zaman sabitiyle kovalar (küçük fark → `smoothingTime`, eşik `Axis.smoothing` ve üstü → ~anında). Hiçbir şey atılmaz,
     sadece yavaşlatılır; yapışkan bant kapatıldı (`hysteresis` 0). One Euro önce (yüksek frekans), Accela sonra.
     Hassas modda eşik × `precisionSmoothingScale` (0.5). Takip boşluğunda reset.
     trace.txt replay (+0.15° yapay mikro adım): seçilen E (yaw 0.6°, pitch 0.8°, süre 2 s): dururken 50/300 kare
     (bant: 53), mikro adımı 0.6-0.9 s'de yumuşakça takip (bant: ancak salınım bandı aşınca sıçrayarak), hızlı dönüş
     gecikmesi yok. Daha sakin G/H ayarları mikro adımı 1.4-2.2 s'de takip ediyordu → kilitlenme için yavaş.
     Birim testleri: Tests/HeadLinkCoreTests/AccelaFilterTests.swift.
   - Kullanıcı: "kesinlikle çok daha iyi, daha smooth olabilir". **Yay çıkışı + çekim zamanı (2026-11-16):**
     `Interpolator.springTime` (`outputSpring`): doğrusal segmentlerden sonra kritik sönümlü yay → hız süreklilik kazanır.
     iPhone 7. double olarak `ARFrame.timestamp` gönderir (56 byte; 48 byte'lık opentrack hâlâ kabul); Mac saat farkını
     min(varış − çekim) ile tahmin eder, filtreler ve segment süresi çekim zamanını kullanır.
     trace.txt replay (120 Hz kare başına sarsıntı / gecikme, direct'e göre): mevcut span 50 ms 0.413 / ~50 ms;
     **span 17 + yay 40 ms 0.287 / ~50 ms (Nuclear)**; span 17 + yay 30 ms 0.292 / ~42 ms (varsayılan).
     Çekim zamanının faydası sentetik zamanlarla ölçülemedi (gerçek kare atlamaları bilinmiyor) — yeni uygulamayla kayıt alınırsa ölçülecek.
     Testler: InterpolatorTests (sapma yok, yay sarsıntıyı azaltır). **iPhone uygulaması yeniden yüklenmeli.**
   - Yay sonrası "daha iyi ama paketler arası süre farkı hissediliyor". Sabit hızlı `probe 300 100` (250 Hz, duvar saatine göre)
     oyunda **daha akıcı** → adımlar bizim zincirde (GFN değil). Hipotez: segmentler varışta başlıyor, Wi-Fi varış jitter'ı hız
     dalgalanması yapıyor → çözüm adayı **jitter buffer** (çekim zamanına göre sabit gecikmeli oynatma).
   - Teşhis için kayıt: menü "Record 10 s Trace" → `ControlCommand.record` → daemon `/Library/Logs/HeadLink-trace.txt`
     (trace satırlarında artık `cap` = çekim zamanı). Test ortamında `HEADLINK_TRACE_FILE` ile yol değiştirilebilir.
   - **Gerçek kayıt (rec1, 2026-11-16/17):** çekim aralığı kusursuz (598/598 = 16.7 ms, kare atlama yok); varış çok düzensiz
     (aralık 0.1-105 ms, min üstü gecikme p50 11 / p95 72 / max 104 ms) → iPhone Wi-Fi paketleri yığın halinde gönderiyor.
     Ayrıca varışa göre boşluk tespiti yanlış alarm veriyordu (daemon log'da 368 "tracking gap" → filtre reset + glide).
   - Düzeltmeler: boşluk tespiti çekim zamanına göre; **jitter buffer** (`playoutDelay`: hedef, çekim zamanı + gecikme
     anında Interpolator'a bırakılır); iPhone `serviceClass = .interactiveVoice` (WMM voice).
     rec1 replay, yüksek frekans hız dalgalanması ("ripple", hareketli ortalamadan sapma; jerk metriği doğal hızlanmayı da
     saydığı için yanıltıcıydı): ideal zamanlama 0.20; tampon yok 0.30; 40 ms 0.25; **60 ms 0.21 (Nuclear)**; 80 ms 0.20.
     Bedel ≈ +45 ms gecikme (60 − medyan jitter 11 − ...). Wi-Fi QoS yığılmayı azaltırsa tampon küçültülecek (yeni kayıtla ölç).
   - **rec2 (QoS + 60 ms tampon ile canlı):** varış gecikmesi p95 72 → **20 ms** (QoS işe yaradı), yığın (<5 ms) çok azaldı,
     ama p99 83 ms ara sıra 100 ms'lik patlamalar sürüyor. Canlı çıktı ripple 0.166 (≈ ideal). rec2 replay ripple:
     ideal 0.16, tampon yok 0.24, 30 ms 0.19, 40 ms 0.18, 60 ms 0.165. Nuclear 60 ms'de kaldı; gecikme hissedilirse 40 ms.
   - Kullanıcı önerisi: boşlukları sahte girdiyle doldur → **geç paket tahmini** (`predictTime`): segment bitip yeni hedef
     gecikirse son kafa hızıyla, e^(-t/τ) ile yavaşlayarak devam (en fazla v·τ, 50 ms sonra dur); gerçek paket gelince
     segment düzeltir. Testin bulduğu hata: hız segmentten alınınca düzeltme segmenti "geri hız" sayılıp ters sekme
     yapıyordu → hız ardışık hedeflerden (`targetVelocity`). rec2 replay (ripple / gecikme): 60 ms 0.165 / +56 ms;
     **30 ms + tahmin 30 ms 0.168 / +26 ms (Nuclear)**; 20 ms + tahmin 0.18 / +16 ms. rec1 (kötü Wi-Fi) 60 ms daha iyi
     (0.21 vs 0.25) → Wi-Fi kötüleşirse playoutDelay 0.06'ya dön. Sekme ölçümü replay'in kendi tutarsızlığı
     (aynı ayar iki koşuda bazen 400 count fark) yüzünden kaba; tutarlı koşularda fark ≤ ~14 count.
   - **MSFS profili (2026-11-17):** `configs/msfs.json` = Nuclear kopyası, yaw `limit` yok. (Wardogs profili oluşturulup
     kullanıcı vazgeçince silindi.) MSFS serbest bakış sadece sağ tuş basılıyken çalışıyor (kullanıcı doğruladı).
     → `holdMouseButton` (1/2/3): sanal mouse raporlarında tuş basılı; sadece duraklatılmamış + hedef uygulama önde +
     son 0.5 s'de poz geldi iken (yoksa macOS'ta sistem genelinde sağ tuş takılı kalırdı). Başlarken/stop'ta bırakılır.
     Köprü: `vhid_set_buttons`. MSFS profili: holdMouseButton 2, targetBundleID `com.nvidia.gfnpc.mall` (GFN ana uygulaması;
     yanlışsa menüde "Waiting for game" görünür — alternatif `com.nvidia.nvcontainer`). Dry-run ile geçişler test edildi.
     **MSFS'te çalıştığı doğrulandı (2026-11-17)** — `com.nvidia.gfnpc.mall` doğru kimlik.
   - MSFS'te 360° serbest bakış var (sınır yok) ama **mouse ivmelenmesi** var: `probe --hold 2` ile 300 c/s merkeze döner,
     1200+ c/s kayar (orta tuş toggle modunda da aynı; ayarlarda kapatma bulunamadı). Pozisyon eşlemesinde doğrusal
     olmama = kayma. Çözüm: `maxSpeed` / `SpeedLimiter` (vektör hız sınırı, aşan kısım sonraki tiklere borç, kaybolmaz).
     MSFS: maxSpeed 550. Gecikme fazla gelirse: MSFS mouse hassasiyetini artır + kazancı aynı oranda düşür.
     `probe` artık `--hold N` alıyor (sanal tuş basılı süpürme). Testler: SpeedLimiterTests (16 test toplam).
5. [~] **Literatür taraması (2026-11-17, IEEE Xplore):** `research/` (CSV'ler + `screening.md`). 644 tekil → 20 ilgili →
   12 tam metin önerisi. Ana çıkarımlar: konum modu hızlı / hız modu isabetli (hibrit fikri); düşük hassasiyet taşmayı
   azaltır (hassas mod destekleniyor); Kalman HCI'da her zaman kazandırmıyor (Camera Mouse 2002) → Kalman denemesi
   ölçümle karar verilmeli; gecikme telafisi titreşimi büyütür (0.7 Hz üstü); kafa dönüşü büyütme uçuş sim'de kabul
   görmüş; nesnel değerlendirme için Fitts / ISO 9241-411 testi önerilir. One Euro (ACM) ve ARKit doğruluğu IEEE dışında.
   **Tam metin (9 makale) → `research/findings.md`.** Öncelikli çıkarımlar: (A) hassas mod hız moduna dönmeli (Gompertz;
   konum modunda istemsiz hareket yüzünden küçük hedefte durmak imkânsız — MeMeA 2015); (B) ISO 9241-9 hedef testi aracı;
   (D) hıza bağlı kısa tahminle gecikme azaltma (Oculus 2014; yavaşta kısalt); (E) Kalman'a geçiş öncelikli DEĞİL
   (1€ daha az gecikmeli; Camera Mouse'ta Kalman faydasız) — önceki önerim geri çekildi.
   - **Hassas mod = hız modu (2026-11-17):** `precisionMode` "velocity" (yeni varsayılan) / "scale" (eski). Düğme basılıyken
     kafanın basış anındaki pozdan sapması kamera **hızını** belirler: Gompertz v = max·exp(−30·exp(−10·|θ|/range))
     (MeMeA 2015 parametreleri). Bırakınca tam eşlemeye glide. `precisionMaxSpeed` 200 c/s, `precisionRange` 10° —
     trace.txt "sabit" bölümünde pitch salınımı 2.4°'ye kadar; range 10'da 12 s'de 7 count kayma (8'de 27, 12'de 2).
     Testler: 18 (velocity: zıplama yok, ±0.5° titreme ≤1 count, hız doğru, bırakınca kafaya döner).
   - **Telefon göz hizasına taşındı (2026-11-17, monitör altında ortada, ~kol boyu, yatay).** rec3: sabitken pitch std
     0.41° → 0.28°, filtrelenmiş pitch aralığı 1.18° → 0.63° (yaw aynı). Hız modu simülasyonu: range 6'da sabitken
     kayma ~0 (0.03 c/s), 3° sapmada 163 c/s. Profiller: precisionRange 10 → 6, pitch smoothing 0.8 → 0.6.
     Menü: kayıt öncesi 5 s geri sayım (Tink sesleri, başlangıçta Hero, sonda Glass; menü çubuğunda rakam).
   - **Hız modu reddedildi (2026-11-17):** kullanıcı "kayıyor gibi, rahat değil" dedi — rate control'ün doğası (kafa ↔ kamera
     konum bağı yok; literatürde de daha az sezgisel, daha çok zihinsel yük). Profiller ve varsayılan `precisionMode`
     "scale"e döndü (kod duruyor). Hassas mod düğmeyi basılı tutmak sorun değil.
   - **Pointing Test (2026-11-17, literatür önerisi B):** menü "Pointing Test…" → tam ekran ISO 9241-9 testi
     (`PointingTest.swift` hesaplar: 4 koşul × 13 hedef halka, ISO sırası, We = 4.133·SD, TP = IDe/MT; taşma = hedeften
     kilit öncesi çıkış; kilit titreşimi = bekleme sırasında RMS). Seçim 0.5 s bekleme. İmleç **GCMouse ham delta**
     ile (macOS ivmelenmesi yok), 1 count = 1 pt, sistem imleci dondurulur. Test açıkken `active` zorla true.
     Sonuçlar `~/Library/Application Support/HeadLink/tests/<tarih>-<profil>.json`. Testler: PointingTestTests (21 toplam).
     İlk koşu (nuclear, normal mod): TP 1.59 bit/s, MT 2.35 s, 0/48 zaman aşımı, kilit titreşimi 4–10 pt, bitiş hatası
     7.6–17 pt; GCMouse Karabiner mouse'unu görüyor. "Taşma %100" aslında kenar titreşimiydi (ISO TRE) → ölçüm ayrıldı:
     `reentryRate` (her yeniden giriş) ve `overshootRate` (girişten sonra W/2'den fazla dışarı çıkış, `maxExcursion`).
     Hata düzeltildi: seçim sonrası `inside` durumu sonraki denemeye taşınıp her denemeye +1 yeniden giriş ekliyordu.
     Hassas modla büyük halka imkânsız (4× kafa dönüşü) → **ince nişan testi (F)**: A 50/100, W 8/16.
     **Sonuç (nuclear, scale hassas mod 0.25/0.35):** normal → hassas: TP 1.21 → 1.79 bit/s (+%48), MT 2.86 → 2.12 s,
     taşma %33 → %12, TRE %57 → %35, zaman aşımı 2 → 0. Hassas mod nesnel olarak doğrulandı.
     Standart test normal mod: TP 1.54, MT 2.44, taşma %12, TRE %23 (düzeltilmiş), titreşim 6.5 pt.
   - **Hıza bağlı tahmin (`leadTime`, `LeadPredictor`, 2026-11-17):** filtrelenmiş açının hızı (30 ms yumuşatma) ile ileri
     tahmin; 10°/s altı 0, 60°/s üstü tam (Nuclear: 40 ms), hassas modda kapalı, boşlukta reset. rec3 kontrolü: sabitken
     tahmini hız ≤ 2.1°/s → titreşim aynen (0 ms ve 40 ms aynı). Hareket tepe hızı ~46°/s. A/B: pointing test (Space + F,
     normal mod) leadTime 0.04 vs taban (standart TP 1.54 / taşma %12; ince TP 1.21 / taşma %33). Testler: 24.
     **Sonuç: fayda yok** (standart TP 1.56 / taşma %17; ince TP 1.20 / taşma %30 / 4 zaman aşımı) → leadTime 0 (kod duruyor).
     Ders: nişan görevinde sınırlayıcı faktör gecikme değil kafa kontrolü + kazanç (hassas modun büyük etkisi bunu destekliyor).
   - **Eğri deneyi (2026-11-17):** exponent 1.3 → 1.6 (yaw+pitch, Nuclear): 2° civarı hassasiyet 12 → 6 count/°, 5°'de
     16 → 12, 30°'de toplam aynı (650), kenarda 28 → 35 count/°. Uçuş sim. çalışmasının "merkezde düşük, kenarda yüksek
     kazanç" önerisi. A/B: pointing test normal mod (taban: standart TP 1.54 / taşma %12; ince TP 1.21 / taşma %33).
     **BEKLİYOR (kullanıcı yoruldu, sonra yapacak):** Reload Profile → Pointing Test Space + F normal modda, exponent 1.6
     sonuçlarını tabanla karşılaştır. Kötüyse 1.4–1.5 dene veya 1.3'e dön.
   - **Göz takibi deneyi (2026-11-17):** iPhone paket sonuna ARKit `lookAtPoint`'ten göz yaw/pitch ekler (72 byte; doubles
     8–9, kafaya göre derece). Trace satırında `eye`. Menü "Gaze Test…": 3×3 nokta, 2.5 s, test sırasında çıkış duraklatılır
     ve trace kaydı alınır, nokta zamanları `tests/*-gaze.json`. Analiz: `tools/analyze_gaze.py` (birini dışarıda bırak
     doğrusal model; kafa / göz / kafa+göz).
     **Sonuç (1 koşu, gözlüklü, ~65 cm):** kafa yaw sabit (0.6° oynama). ARKit göz yaw aralığı sadece 15.5° (ekran ~45°
     göz dönüşü gerektirir → ~3× sıkışık) ve asimetrik (sol −5°, sağ +10°). Birini dışarıda bırak hatası: sadece göz
     x ≈ 9°, y ≈ 3°; kafa+göz x ≈ 5°, y ≈ 4°. → Nişan/kilitlenme için çok kaba; ancak kaba bölge (3×3 ≈ 19° hücre)
     ya da "kenara bakınca görüşü kaydır" (extended view) için olası. Karar kullanıcıda.
     **Gözlüksüz koşu:** göz yaw aralığı 18.9° (gözlüklü 15.5°), hâlâ asimetrik (−5 / +13°), bazı noktalarda sd 2–4°.
     Sadece göz: x ≈ 7°, y ≈ 2° (gözlüklü 9° / 3°). Gözlük biraz kötüleştiriyor ama gözlüksüz de nişan için çok kaba.
     (Kafa+göz modeli 9 noktayla 4 özellikte aşırı uyuyor, gözlüksüzde 7.5°.)
   - **Ayrıntılı kalibrasyon (D: 25 kalibrasyon + 8 ayrı doğrulama noktası, 2 s, gözlüksüz):** göz yaw aralığı 21.8°
     (sol −7 / sağ +15°, sağ kenarda sd 3–4° — kararsız). **Görülmemiş doğrulama noktalarında, eğrisel (quadratic)
     sadece-göz modeli: x ≈ 3.1° (%5.5 ekran genişliği), y ≈ 1.8°, en kötü nokta 9.2°.** Doğrusal: x 4.0° / en kötü 13°.
     → "Bak-bas göz sıçraması" (kullanıcı fikri) için umut verici; quadratic model + kalibrasyon kullanılacak.
   - **Göz sıçraması (2026-11-17, HOTAS düğme 2):** `GazeCalibration` (quadratic, Gaze Test D sonrası otomatik fit →
     `~/Library/Application Support/HeadLink/gaze-calibration.json`; mevcut test ile oluşturuldu: doğrulama hatası %5.5
     genişlik / %5.6 yükseklik, ekran 1920×1080 pt). Daemon son 0.3 s göz ortancasını status'ta verir; app tahmin edilen
     noktayı merkeze getirecek `snap(dx,dy)` gönderir → Mapper ofseti (glide, limit korunur, recenter sıfırlar).
     Ölçek `gazeCountsPerScreen` (oyun FOV'una bağlı; Nuclear 450, MSFS 600 — tahmin, denemeyle ayarlanacak);
     Pointing Test'te otomatik ekran genişliği (1 count = 1 pt). Testler: 28.
     **İlk deneme: "asla baktığım yere gitmiyor".** Tasarım hataları: (1) ARKit göz açısı kafaya göre — kafa dönükken
     bakış = göz + kafa; düzeltme: kafanın recenter pozuna göre açısı / `screenVisualWidth` (57°) eklenir (status'ta
     headYaw/headPitch). **Recenter ekran ortasına bakarken yapılmalı.** (2) Testte imleç ortada değil → sıçrama imleçten
     bakış noktasına. Teşhis: testte sarı artı = tahmin edilen bakış noktası (1.5 s); menüde "Gaze → (x,y) eye… head…".
     İkinci deneme: "göz tahmini zayıf, genelde aşağı sapıyor" → sabit kayma. **Kayma düzeltmesi:** her recenter'da
     (ekran ortasına bakarken) model tahmini − merkez = bias kaydedilir, sonraki sıçramalardan çıkarılır (app'te, oturum boyu).
     Üçüncü: "sadece azaldı" → kafa terimi varsayımı (57°) şüpheli. **Veriden öğrenme:** Pointing Test her düğme 2 basışını
     hedefle etiketleyip kaydeder (`gazeSamples`); `GazeCalibration` isteğe bağlı kafa terimleri (8 katsayı, `usesHead`);
     `tools/refit_gaze.py` ayrıntılı kalibrasyon noktaları (`tests/gaze-calibration-dots.json`, arşivlendi) + basışlarla
     yeniden kurar, sistematik/rastgele hata ayrımını raporlar, `--write` ile kaydeder (menü Reload Profile yükler).
     Kullanıcı gözlemi: her bakıştan sonra recenter edince tahmin daha isabetli → hata kafa hareketiyle büyüyor.
     Kullanıcının protokolü: **Gaze Test "A" (nişan) modu** — ortada odak noktası, takip duraklatılmış, her hedef için
     merkeze bak → düğme 3 (kayma sıfırla) → hedefe bak → düğme 2 (sadece tahmin + sarı artı, kamera oynamaz), 20 hedef →
     `tests/*-gazeaim.json`; analiz `tools/analyze_gaze_aim.py` (bölgeye göre işaretli hata).
     **Nişan testi sonucu (20 hedef, kafa ±1° sabit, her hedefte kayma sıfırlama):** |x| %8.2 genişlik (≈4.7°), |y| %10
     yükseklik (≈3.2°); medyan uzaklık 157 pt / 1920, %80'lik 328 pt. Kalan sistematik: sağda +%12, solda −%5 (yatay ölçek
     ~%25 fazla; scale 0.80), dikeyde her yerde yukarı −%8 (merkez biası +0.12 ama ölçek farklı). → Kalibrasyon oturumlar
     arasında **ölçek** olarak da kayıyor; tek noktalı kayma düzeltmesi yetmiyor. Hızlı ofset+ölçek yeniden ayarı
     (birini dışarıda bırak) x %4.6, y %7.1'e indirir — pratik taban. 1 kötü recenter okuması (bias x +0.51, muhtemelen göz
     kırpma) tahmini köşeye fırlattı → recenter'da göz verisi kontrolü gerekir.
     **Hızlı ayar (Gaze Test → Q, oturum başına ~10 s):** 5 nokta (merkez + köşeler 0.15/0.85), nokta başına 1.1 s
     yerleşme + 5 status örneğinin ortancası; eksen başına kayma+ölçek (`GazeAdjust`, `gaze-adjust.json`). Sıçrama:
     ham model (+ kafa) → adjust → − recenter bias. **Göz kırpma koruması:** recenter'da yeni bias öncekinden > 0.2
     farklıysa (ilk seferde |bias| > 0.2) yok sayılır + Funk sesi. Testler: 30.
     **Hızlı ayar sonucu: daha kötü.** Ayar dikey ölçeği 2.0 buldu (aşağı bakınca göz kapağı iniyor, ARKit göz pitch'i
     doyuyor → 5 noktalık doğrusal fit büyütüyor). Nişan testi: |x| %9.5, |y| %14.2 (ayarsız ilk koşu %8.2 / %10);
     bölgeye göre sapmalar dağınık (solda x +%19, sağda y −%21). Arada bir koşuda kafa ±13° oynadı → |x| %16.6.
     **Sonuç: iPhone ARKit göz tahmini oturumdan oturuma ve bakış yönüne göre kararsız; göz sıçraması güvenilir değil.**
     **RAFA KALDIRILDI (2026-11-17):** düğme 2 profillerden çıkarıldı, hızlı ayar dosyası `gaze-adjust.rejected.json` olarak
     devre dışı. Kod, Gaze Test (Space/D/A/Q), analiz scriptleri ve iPhone göz verisi duruyor — daha iyi sensör/yöntem
     (ör. ham ön kamera görüntüsünden göz bebeği modeli, Tobii) gelirse altyapı hazır. Mac kamerası: kapak kapalı +
     sadece RGB, ARKit yok → alternatif değil.
6. [~] **AirPods kaynağı (2026-12-05, deneysel, macOS 14+):** menü uygulaması `AirPodsSource` (CMHeadphoneMotionManager,
   sadece dönüş; ölçüm: sensör 50 Hz, ara sıra ~130 ms delik, Bluetooth varışı yığın halinde, p95 ~97 ms) → imzalı poz paketi 127.0.0.1:4242 (`PoseSender`, kamera ile ortak). Çekirdek `HeadphonePose`:
   yaw ilk örneğe göre göreli + ±180 sarma, işaretler iPhone ile aynı (sola = eksi, yukarı = artı pitch; pitch işareti
   gerçek AirPods ile doğrulanmadı → ters ise `invert`); iki örnek arası >1500°/s yaw sıçraması = referans sıfırlama
   (Spatial Audio açılınca olduğu bildiriliyor) → görüş kıpırdamaz. Çekim zamanı = `motion.timestamp` (mach uptime).
   Bağlantı kopunca referans sıfırlanır; duraklatmada durdurulmaz (referans korunur). Profilde isteğe bağlı `airpods`
   bölümü (`PoseSourceKind`, `SourceProfile.effective(_:source:)`); yoksa iPhone ayarları + `gapThreshold` 0.35
   (yeni ayar, varsayılan 0.1: deliklerde filtre reset + glide titretiyordu — log'da 1-3 s'de bir "tracking gap 120-220 ms").
   Bluetooth bazen ~1 s'de bir ~100 ms takılıp 5 paketi yığın halinde getiriyor (bazen hiç yok: p95 22 ms) → otomatik tampon
   p95'e göre 100-120 ms'ye çıkıyordu. Yeni `maxPlayoutDelay` (varsayılan 0.12). Replay (air1 hareketi + takılmalı varış
   deseni, ripple / gecikme): otomatik 0.13 / ~100 ms; **tavan 60 + predictTime 60: 0.13 / ~67 ms (AirPods varsayılanı)**;
   tavan 50: 0.13 / 58 ms; tavan 60 + tahmin 30: ripple tutarsız (0.125-0.165). İyi Bluetooth'ta hepsi ~33 ms.
   Replay gürültüsü büyük (aynı ideal koşu 0.12-0.16). Info.plist `NSMotionUsageDescription`
   (hardened runtime için ek entitlement gerekmiyor). Fikir: dmucli/trackir-macos (MIT) — README'de teşekkür; kod bizim.
   **Oyunda doğrulandı (2026-12-05, DCS profili): "iyi çalışıyor".** trackir-macos sonradan okundu (kod alınmadı): AirPods 3'te pitch + = yukarı doğrulanmış (bizimle aynı);
   AirPods sadece Mac'in ses çıkışıyken hareket gönderiyor (UI/README'de yazıyor); izin paneli "Motion & Fitness".
   Onların ek fikirleri (AirTracker'dan): isteğe bağlı yavaş yaw kayma düzeltmesi (≤ N°/s merkeze çekme) — eklenmedi.
   - **Controls sekmesi (2026-12-05):** JSON'suz joystick düğmesi atama (Recenter/Pause/Precision: "Set…" → düğmeye bas →
     seçili profile `<action>Button` = {device: tam ürün adı, button}; aynı düğme diğer işten çıkar; bırakma olayı yutulur).
     Hassasiyet kalibrasyonu: oyun içi kısayol ⌃⌥↑ / ⌃⌥↓ = yaw+pitch kazancı ×1.15 / ÷1.15 (5–80, 0.5'e yuvarlı), hemen
     profile yazılır (aktif kaynağın bölümüne), ses: Tink / Pop, sınırda Funk. Akış: merkezle → kafayı rahat sınıra çevir →
     kamera istenen yere gelene kadar ↑/↓. Sihirbaz yerine bu seçildi (oyun öndeyken app penceresine tuş gitmiyor).
   - **Joystick çıkışı: recenter "tak" ve kayma (2026-12-07):** (a) recenter anında tamponda/interpolatörde bekleyen
     sayımlar yeni merkezde kalıcı ofset oluyordu → taban artık mapper'ın toplam hedefi; (b) her profil yeniden yükleme
     (Tuning, ⌃⌥↑/↓) görünümü merkeze atıp o anki kafa pozunu merkez yapıyordu → `Engine.Carryover` (aynı profil);
     (c) 0.25 s doğrusal geçiş → `joystick.recenterTime` 0.5 s smoothstep. Durağan sola kayma için kodda biriken hata
     bulunamadı; sürerse baş sabitken "Record 10 s Trace" (`trace` raw yaw + `joy` satırları) ile ölç.
4. [ ] İsteğe bağlı: profiller, hız modu, iPhone'da Mac otomatik bulma (Bonjour).

## Amaç
Mac'te GeForce Now (GFN) üzerinden oyun oynuyorum (uçuş/yarış simülasyonları ve benzeri, belirli bir oyuna bağlı değil).
GFN, TrackIR/FreeTrack gibi head tracking verisini buluta iletmiyor; yalnızca klavye, mouse,
gamepad (ve bazı HOTAS) iletiyor. Amaç, kafa hareketiyle oyun kamerasını kontrol edebilmek.

## Kısıtlar
- Mac standda kapalı duruyor, **Mac kamerası kullanılamaz**. Kamera olarak iPhone (Face ID / TrueDepth) kullanılacak.
- iPhone ve Mac aynı Wi-Fi ağında.
- macOS, Apple Silicon. Swift / SwiftUI biliyorum.
- Oyun buluttaki makinede çalışıyor; oraya yazılım kuramıyorum. Her şey yerelde (Mac + iPhone) olmalı.

## Şimdiye kadarki fikir (başlangıç noktası, karar değil)
- iPhone ARKit ile yüzü takip eder, açıları Wi-Fi üzerinden Mac'e gönderir.
  Hazır seçenek: SmoothTrack uygulaması (opentrack UDP formatı, port 4242, 6 double: x, y, z, yaw, pitch, roll).
- Mac bu açıları GFN'in ilettiği bir girdiye çevirir. En olası aday: **sentetik mouse hareketi** (CGEvent delta).
  Alternatif: sanal gamepad (sağ analog). Ama bu konum değil hız kontrolü olduğu için daha az doğal.
- Mouse yaklaşımında beklenen sorunlar: kayma (drift), merkezleme ihtiyacı, oyundaki mouse ivmelenmesi.

## Tartışılacak açık sorular
1. GFN sentetik CGEvent mouse'u iletiyor mu, yoksa ham HID mi okuyor? (Sanal HID gerekirse: Karabiner DriverKit VirtualHIDDevice.)
2. Mouse mu, sanal gamepad mi, ikisi de seçenek olarak mı?
3. Kafa açısı → kamera eşlemesi: yumuşatma, ölü bölge, eğri, merkezleme/duraklatma nasıl olmalı?
4. Mac tarafı: önce CLI mı, doğrudan menü çubuğu uygulaması mı?
5. iPhone tarafı: SmoothTrack ile mi devam, kendi ARKit uygulamamı mı yazayım?
6. Farklı oyunlar için profil (oyun başına ayar) gerekli mi?
