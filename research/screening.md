# HeadLink literatür taraması (IEEE Xplore, 2026-11-17)

Problem: kamerayla kafa pozunu izleyip **mouse girdisine** çeviren sistem (görüş/işaretçi kontrolü).

## Süreç
- 7 sorgu (q1 sistemler, q2 eşleme, q3a filtreleme, q3b tahmin, q4 algılama, q5 oyun/simülasyon, q6 değerlendirme),
  yıl 2010–2026 (bazı klasikler eski), Conferences + Journals. CSV'ler: `q*.csv`.
- 691 kayıt → 644 tekil → başlık + anahtar kelime ön eleme → **61 özet okundu** → **20 ilgili** → tam metin önerisi 12 (+2 IEEE dışı).
- Not: dışa aktarma dosya adları tarih damgalıydı; içerik parmak iziyle sorgulara eşlenip yeniden adlandırıldı.

## İlgili bulunanlar (özet düzeyinde)

| ID | Yıl | Makale | Neden önemli | Tam metin |
|---|---|---|---|---|
| 292 | 2015 | Evaluation of control modes for head motion-based control (MeMeA) | **Konum modu vs hız modu**, Fitts testi: konum daha hızlı, hız daha isabetli ve ekran mesafesine duyarsız | ✅ |
| 7 | 2002 | Head-operated computer controls: effect of control method (Interacting with Computers) | Düşük hassasiyet ve hız kontrolü **taşmayı (overshoot) azaltıyor**; düşük hassasiyet genelde daha hızlı | ✅ |
| 23 | 2004 | Adaptive software for head-operated computer controls (IEEE TNSRE) | Hassasiyeti kullanıcıya göre **otomatik ayarlayan** yazılım hızı artırmış | ✅ |
| 57 | 2002 | Evaluation of tracking methods for HCI (Camera Mouse) | 2/4/6 boyutlu **Kalman filtresi eklemek HCI için daha iyi sonuç vermemiş** | ✅ |
| 636 | 1997 | Predictive head movement tracking using a Kalman filter (IEEE TSMC-B) | Kafa hareketi için Kalman tahmini; sabit ivme modeli + uyarlamalı yaklaşım | ✅ |
| 362 | 2013 | Multiple model approach… delta quaternions (IEEE T-Cyb) | Çoklu model EKF ile kafa yönelimi tahmini, tek modelden iyi | ✅ |
| 387 | 2014 | Head tracking for the Oculus Rift (ICRA) | Endüstri pratiği: düşük maliyetli tahminle gecikmeyi "dramatik" azaltma | ✅ |
| 159 | 1996 | Phase lead filters to compensate lags in head-coupled displays (IEEE TSMC-A) | **Gecikme telafisi ~0.7 Hz üstünde titreşimi büyütür** — tahmin/gürültü ödünleşimi | ✅ |
| 199 | 2017 | Guided head rotation and amplified head rotation (IEEE VR) | Kafa dönüşünü büyütme kabul görmüş; oyuncularda daha iyi | ✅ |
| 553 | 2013 | Amplified head rotations… flight simulation training (IEEE VR) | Uçuş simülasyonunda büyütülmüş yaw/pitch: iş yükü/simülatör hastalığı artmadan fayda | ✅ |
| 287 | 2023 | Mouse Sensitivity in First-Person Targeting Tasks (IEEE ToG) | Görüş kontrolünde **optimum hassasiyet aralığı** (hız–isabet ödünleşimi), ölçüm yöntemi | ✅ |
| 635 | 2012 | Evaluation of vision-based head-trackers for assistive devices | Kafa takipçilerini **uyarlanmış Fitts testi** ile karşılaştırma yöntemi | ✅ |
| 172 | 2003 | UKF vs EKF for quaternion motion (head/hand) | Yönelim filtrelemede UKF | belki |
| 48 | 2017 | Stable six-DoF head-pose tracking in assistive technology | İstemsiz kafa hareketini filtrelemek için olasılıksal füzyon | belki |
| 259 | 2007 | Non-isomorphic 3D rotation in surround screen VE | Doğrusal olmayan dönüş büyütme | belki |
| 139 / 108 | 2023/25 | Rotation gains for seated VR / CaliView | Büyütmenin algı sınırları, dinamik kazanç | belki |
| 19 | 2002 | The Camera Mouse (IEEE TNSRE, 376 atıf) | Alanın temel sistemi (referans) | belki |
| 368 / 544 | 1998/2004 | Predictive Kalman / particle filter for head tracking latency | Ek tahmin karşılaştırmaları | belki |
| 352 | 2026 | Head pose prediction + frame time jitter compensation for VR/AR game engines | Tahmin + kare zamanı titreşimi telafisi birlikte — bizim problemimize çok yakın | belki |

## IEEE dışında eklenmesi gereken (taramada çıkmadı)
- Casiez, Roussel, Vogel — **"1€ Filter"** (ACM CHI 2012): kullandığımız One Euro filtresinin kaynağı.
- **opentrack** kaynak kodu ve belgeleri (Accela filtresi, eğriler) — akademik değil ama pratik referans.
- ARKit / TrueDepth yüz takibi doğruluğu (q4'te IEEE'de neredeyse hiç yok; muhtemelen MDPI Sensors vb.).

## Hariç tutma gerekçeleri (özet)
Göz takibi ve EMG/ağız/yanak ile tıklama odaklı erişilebilirlik sistemleri, 360° video görüş alanı tahmini (ağ/bant
genişliği odaklı), 3D ses/HRTF, robotik ve tıbbi görüntüleme, yüz algılama/landmark ağları (algılama tarafı ARKit'te hazır).
