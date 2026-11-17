# Tam metin bulguları ve tasarım çıkarımları (2026-11-17)

Okunan: 9 makale (8 IEEE + 1€ filtresi, ACM CHI 2012). Erişilemeyen 4 makale aşağıda.
Okuma derinliği: yöntem, sonuç ve tartışma bölümleri. Camera Mouse 2002 (tracking methods) taranmış PDF; özet kullanıldı.

## Bulgular

### 1. Konum modu ve hız modu — Evaluation of control modes (MeMeA 2015)
- 10 katılımcı, ISO 9241-9 Fitts testi, ekrana 50 ve 100 cm mesafe.
- **Konum modu** anlamlı olarak daha hızlı ve sezgisel (hız puanı 3.9'a karşı 2.7).
- **Hız modu**nda hedefte sabit durmak anlamlı olarak daha kolay (3.6'ya karşı 2.5), hata oranı mesafeden bağımsız.
- Konum modunun sorunu bizimkiyle aynı: *"nefes ve doğal titreme gibi istemsiz hareketler imleci hiç durdurmuyor; belirli
  bir boyutun altındaki hedeflerde sabit durmak imkânsız"*.
- Hız modunda **Gompertz eğrisi** kullanılmış: küçük açılarda hız çok yavaş artıyor (sabit durmayı kolaylaştırıyor),
  orta açılarda doğrusal, büyük açılarda doyuma ulaşıyor (a = 1000 px/s, b = −30, c = −10).
- Öneri: hız önemliyse konum, hassasiyet önemliyse hız modu.

### 2. Kazanç: hız–isabet ödünleşimi — Adaptive software for head-operated controls (IEEE TNSRE 2004)
- Kazanç arttıkça (0.17 → 1.0 cm/°) isabet artıyor ama hız düşüyor; optimum kullanıcıya özgü.
- Karar kuralı: 0.34 cm/° kazançta hız < 1.7 bit/s **veya** taşma > %10 ise kazancı düşürmek hızı artırıyor.
- Otomatik kalibrasyon: kısa bir hedef seçme testinden (500 ms bekleme) kazancı seçen yazılım hızı anlamlı artırmış.

### 3. Doğrusal olmayan büyütme — Amplified head rotations, flight simulation (IEEE VR 2013)
- Sabit büyütme uygun değil: hedef açıya ulaşan kazanç, merkezde **titreşime yol açacak kadar fazla**.
- Çözüm: **merkezde birim kazanca yakın, kenarlarda büyük** kazanç; eksen başına ayrı profil; pilot geri bildirimiyle ayar.
- Tek ekran + büyütülmüş yaw/pitch, üçlü ekrana göre iş yükü veya simülatör hastalığı artırmadan iyi sonuç vermiş.

### 4. Tahmin — Head tracking for the Oculus Rift (ICRA 2014)
- Üç yöntem, 20 ms ileri tahmin: tahmin yok (ort. 1.46°), sabit hız (0.19°), sabit ivme (0.08°). 40 ms'de bile ort. 0.17°.
- *"Tahmin, kafa yavaş dönerken gürültüyü belirgin şekilde büyütür"* → hız/ivme tahminleri Savitzky–Golay ile yumuşatılıyor
  ve **yavaş dönüşlerde tahmin süresi kısaltılıyor**.
- Kafa hareketi değerleri: tipik ~60°/s ve 500°/s², hızlı ~240°/s ve 850°/s².

### 5. Gecikme telafisinin sınırı — Phase lead filters (IEEE TSMC-A 1996)
- 40 ms ve üstü ek gecikme kafayla izleme performansını düşürüyor.
- Faz ilerletme filtreleri ~0.7 Hz üstünde birden büyük kazanç verdiği için **titreşimli görüntü** üretiyor.
- Telafi süresi gerçek gecikmeden büyükse performans **kötüleşiyor**.

### 6. Filtre seçimi — 1€ Filter (ACM CHI 2012), Camera Mouse tracking methods (2002)
- 1€: aynı titreşim azaltımında **Kalman, hareketli ortalama ve üstel yumuşatmadan daha az gecikme**. Kalman'ın gecikmesi
  hareketli ortalamaya benzer.
- Ayar prosedürü: β = 0, sabit dururken fcmin'i titreşim kaybolana kadar ayarla; sonra hızlı hareket ederken β'yı gecikme
  kaybolana kadar artır.
- Camera Mouse (özet): 2/4/6 boyutlu Kalman eklemek HCI görevlerinde daha iyi sonuç vermemiş.

### 7. Görüş kontrolünde hassasiyet — Mouse Sensitivity in First-Person Targeting (IEEE ToG 2023)
- Birinci şahıs görüşünde hassasiyet "dönüş açısı / fiziksel yer değiştirme" ile tanımlanmalı; işaretçi CD kazancı
  doğrudan karşılaştırılamaz.
- **Anlamlı bir optimum hassasiyet aralığı** var (hız–isabet ödünleşimi); deneyle bulunur.

### 8. Delta kuaterniyon çoklu model (IEEE T-Cyb 2013)
- Çoklu model EKF, tek modelden daha iyi yönelim tahmini (VR/HMD). Bizim için ancak tahmine ciddi yatırım yaparsak önemli.

## Tasarımımız için çıkarımlar

| # | Çıkarım | Kanıt | Bizim durumumuz | Öneri |
|---|---|---|---|---|
| A | **Hassas mod = hız modu** olmalı | 1, 2 | Hassas mod konum modunda kazancı düşürüyor; istemsiz hareket hâlâ kamerayı oynatıyor | Düğme basılıyken kafa ofseti → kamera **hızı** (Gompertz benzeri eğri, küçük açıda ~0). Bakarak kilitlenme için en güçlü aday. |
| B | **Nesnel değerlendirme aracı** | 1, 2, 7 | Ayarları "his" ve replay ile yapıyoruz | ISO 9241-9 tarzı hedef testi (Mac'te tam ekran sayfa). Kazanç ve mod karşılaştırması + 2'deki gibi otomatik kalibrasyon. |
| C | Merkezde düşük, kenarlarda yüksek kazanç | 3 | Tek üslü eğri (exponent 1.3) — doğru yönde | Eksen başına çizilebilir eğri ileride; şimdilik exponent yeterli. |
| D | **Hıza bağlı tahminle gecikmeyi azalt** | 4, 5 | 30 ms tampon + 40 ms yay; tahmin sadece geç paketlerde | Sabit hız tahmini (20–40 ms), yavaş hareketlerde kısaltılarak; hedef: yay/tampon gecikmesini telafi etmek. 5'e göre telafi gerçek gecikmeyi aşmamalı. |
| E | **Kalman'a geçiş öncelikli değil** | 6 | Önceki önerim Kalman'a geçmekti | Kanıt karışık: 1€ daha az gecikmeli, Camera Mouse'ta Kalman fayda sağlamamış. Mevcut 1€ + Accela korunur. |
| F | 1€ ayar prosedürünü uygula | 6 | minCutoff/beta kayıtlarla seçildi | B'deki araçla ya da kayıtla iki adımlı prosedür. |

## Erişilemeyenler (kapsanma durumu)
- Head-operated computer controls: effect of control method (2002, Elsevier): aynı yazar grubunun 2004 makalesi (2) ve 2015
  çalışması (1) aynı soruyu kapsıyor.
- Predictive head movement tracking using a Kalman filter (1997): Oculus (4) ve DQ (8) tahmin konusunu kapsıyor.
- Guided/amplified head rotation (2017): büyütme konusunu uçuş simülasyonu çalışması (3) kapsıyor; yazarların sitesinde
  açık erişimli PDF olabilir.
- Evaluation of vision-based head-trackers (2012): ISO 9241-9 yöntemi (1)'de ayrıntılı.
