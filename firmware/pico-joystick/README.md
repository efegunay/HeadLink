# HeadLink Pico Joystick

Raspberry Pi Pico W / WH (RP2040) firmware'i. Pico, Mac'e **Thrustmaster HOTAS Warthog Joystick (044f:0402)** olarak takılır. GeForce NOW bu VID:PID'yi izin listesinde tuttuğu için cihazı buluttaki DCS'e iletir. HeadLink (ya da şimdilik `tools/axis_sweep.py`) X/Y eksen değerlerini gönderir; DCS'te bunlar "Absolute Camera Horizontal/Vertical View" eksenlerine bağlanır.

Örnek alınan çalışan proje: [dustinbowers/geforce-now-hotas-proxy](https://github.com/dustinbowers/geforce-now-hotas-proxy) (Pi 4 + aynı kimlik, 2026-11-01'de GFN Mac'te doğrulanmış).

> **Durum:** Derlendi, donanımda henüz test edilmedi.

## İki çalışma modu (tek firmware)

| Mod | USB'de görünen | Veri yolu | Ne zaman |
| --- | --- | --- | --- |
| **USB seri** (varsayılan) | Warthog joystick + seri port (`/dev/cu.usbmodem…`) | USB seri | Önce bunu dene |
| **Wi-Fi UDP** (yedek) | Sadece Warthog joystick (gerçek cihazla birebir) | Wi-Fi, UDP port 4950 | GFN seri portlu bileşik cihazı kabul etmezse |

Modlar arası geçiş:
- USB → Wi-Fi: `python3 tools/axis_sweep.py wifi-setup "AğAdı" "şifre"` (ayar Pico'nun flash'ına kaydedilir, firmware güncellemesinde silinmez)
- Wi-Fi → USB: `python3 tools/axis_sweep.py --udp auto usb-mode` **ya da** Pico çalışırken BOOTSEL tuşunu 3 saniye basılı tut.

LED: hızlı yanıp sönme = Wi-Fi bağlanıyor, yavaş yanıp sönme = hazır / veri yok, sabit = veri geliyor.

Pico 500 ms boyunca veri almazsa eksenler yumuşakça (~0,3 sn) merkeze döner (HeadLink kapanırsa kamera ortaya gelir).

## Adım adım (donanım gelince)

### 0. Hazırlık (Mac)

```bash
pip3 install pyserial
```

GFN'nin izin listesinde 0402 hâlâ var mı, kontrol et (044f satırında `0402` görmelisin):

```bash
strings -a /Applications/GeForceNOW.app/Contents/Frameworks/libGeronimo.dylib \
  | grep -oE '\b[0-9a-f]{4}:[0-9a-f]{4}\b' | sort -u
```

### 1. Firmware'i yükle (BOOTSEL sürükle-bırak)

1. Pico'daki beyaz **BOOTSEL** tuşuna basılı tut.
2. Basılı tutarken kabloyu Mac'e tak, sonra tuşu bırak.
3. Finder'da **RPI-RP2** adında bir disk çıkar.
4. `prebuilt/headlink_pico_joystick.uf2` dosyasını o diske sürükle.
5. Disk kendiliğinden kaybolur, Pico yeniden başlar ve LED yavaş yanıp sönmeye başlar. ("Disk düzgün çıkarılmadı" uyarısı normal.)

Sonraki güncellemelerde tuşa gerek yok: `python3 tools/axis_sweep.py bootsel` Pico'yu tekrar RPI-RP2 moduna alır.

### 2. Mac görüyor mu?

```bash
system_profiler SPUSBDataType | grep -A8 -i warthog   # "Joystick - HOTAS Warthog", Vendor ID 0x044f, Product ID 0x0402
ls /dev/cu.usbmodem*                                 # seri port
python3 tools/axis_sweep.py info                     # "HLJOY v1.0.0 mode=usb ..." yazmalı
```

İstersen eksenleri Mac'te canlı izle: `brew install hidapitester`, sonra bir terminalde
`hidapitester --vidpid 044F:0402 --open --read-input-forever` ve diğerinde `python3 tools/axis_sweep.py sweep`.
Bayt 4-5 = X, 6-7 = Y değişmeli.

### 3. GeForce NOW cihazı alıyor mu?

1. GFN'de DCS oturumu başlat (Pico takılı olsun).
2. Bir terminalde: `python3 tools/axis_sweep.py sweep`
3. Log'a bak:

```bash
D="$HOME/Library/Application Support/NVIDIA/GeForceNOW"
grep -a 'GSHID: Supporting' "$D/geronimo.log" | tail -3   # 044F:0402 listede olmalı
grep -a 'Plugging' "$D/geronimo.log" | tail -3            # "Plugging 044F:0402" = cihaz buluta gitti ✅
grep -a 'Invalid device for synthesizing' "$D/geronimo.log" | tail -3   # boş olmalı
```

4. DCS'te: **Options → Controls → Axis Commands → Axis Tune**, cihaz olarak "Joystick - HOTAS Warthog" seç. Sweep çalışırken X/Y çubukları hareket etmeli.

**Plugging yoksa** → büyük ihtimalle seri portlu bileşik yapı sorun. Wi-Fi moduna geç (aşağıda) ve 3. adımı tekrarla.

### 4. DCS'te eksenleri bağla

DCS, Warthog'u tanıdığı için bazı uçaklarda X/Y'yi otomatik olarak **Pitch/Roll**'a bağlar. Her uçak için:

1. Controls ekranında üstten uçağı seç, kategori **Axis Commands**.
2. "Joystick - HOTAS Warthog" sütununda Pitch ve Roll'daki `JOY_X` / `JOY_Y` bağlarını temizle (Clear).
3. Ayrı bir terminalde sadece bir ekseni oynat:
   - `python3 tools/axis_sweep.py sweep --axis x` → **Absolute Camera Horizontal View** satırında Warthog sütununa çift tıkla, `JOY_X` algılansın.
   - `python3 tools/axis_sweep.py sweep --axis y` → **Absolute Camera Vertical View** için `JOY_Y`.
4. Kamera ters dönüyorsa Axis Tune'da **Invert** işaretle.
5. Ölü bölge / eğri gerekmez (deadzone 0, curvature 0); ayarı HeadLink yapacak.

### 5. Wi-Fi yedeği (gerekirse)

```bash
python3 tools/axis_sweep.py wifi-setup "AğAdı" "şifre"
```

Pico yeniden başlar, seri port kaybolur, Mac'te sadece joystick kalır. LED hızlı yanıp sönüyorsa ağa bağlanıyor, yavaşa döndüyse hazır. Sonra:

```bash
python3 tools/axis_sweep.py --udp auto info                 # Pico'yu ağda bulur, IP'sini yazar
python3 tools/axis_sweep.py --udp 192.168.1.XX sweep --axis x
```

Notlar: Pico W sadece 2.4 GHz ağlara bağlanır. Router'da Pico'ya sabit IP (DHCP rezervasyonu) vermek iyi olur. Bağlanmazsa BOOTSEL'i 3 sn basılı tutup USB moduna dön.

## Kimlik: Warthog mu T.Flight mı?

2026-12-06 testi: Warthog (0402) kimliğiyle GFN cihazı kabul ediyor ama kamerada hareket "düşük FPS" gibi kesik geliyor; gerçek T.Flight Hotas One (b68d) aynı eksende akıcı. Bu yüzden firmware T.Flight Hotas One kimliğini de taklit edebiliyor (gerçek cihazdan alınmış 116 baytlık tanımlayıcı, 10 bit X/Y):

```bash
python3 tools/axis_sweep.py identity tflight   # gerçek T.Flight'ı test sırasında çıkar (aynı VID:PID)
python3 tools/axis_sweep.py identity warthog   # geri dön
```

DCS'te kimlik değişince yeni bir sütun çıkar; varsayılan eksen bağlarını (Pitch/Roll/Thrust/Rudder) temizleyip Absolute Camera eksenlerini yeniden bağla.

## Seri port takılmaya yol açıyor (2026-12-06)

Seri portlu (HID + CDC) yapıda GFN hareketi "düşük FPS" gibi kesik iletiyor; aynı hareketi Pico kendisi üretip sadece HID olarak gösterdiğinde (demo modu) akıcı. Bu yüzden **sadece-HID modu** var: Mac komutları HID çıkış raporu (Warthog, rapor 1, 11 bayt) veya feature raporu (T.Flight, 0xF2, 63 bayt) içinde yollar. İkili eksen çerçevesi: `'a'`, int16 x LE, int16 y LE.

```bash
python3 tools/axis_sweep.py hid-mode          # seri moddayken
python3 tools/axis_sweep.py --hid sweep       # bundan sonra --hid ile
python3 tools/axis_sweep.py --hid usb-mode    # seri moda dön (veya BOOTSEL 3 sn)
```

## Protokol (HeadLink için)

Satır tabanlı metin, her komut `\n` ile biter. Seri: herhangi baud. UDP: port 4950, bir paket bir veya birden çok satır.

| Komut | Anlamı |
| --- | --- |
| `A <x> <y>` | Eksenler, -32767..32767, 0 = merkez |
| `B <mask>` | Düğmeler 1..19 bit maskesi (ör. `B 1`, `B 0x4`) |
| `C` | Merkez + düğmeleri bırak |
| `T <ms>` | Otomatik merkezleme süresi (0 = kapalı, varsayılan 500, kaydedilmez) |
| `M <ms>` | Çıkış yumuşatma: -1 = otomatik (varsayılan, ~bir host aralığı), 0 = kapalı. Pico hedefe 250 Hz'de doğrusal gider |
| `S <hz>` | Raporu değişmese de bu hızda tekrar gönder (0 = sadece değişince, varsayılan) |
| `I` | Bilgi satırı (`HLJOY v… mode=…`) |
| `W\t<ssid>\t<şifre>[\t<port>]` | Wi-Fi'ı kaydet, Wi-Fi moduna geç (sadece seri) |
| `U` | USB seri moduna dön |
| `P <0\|1>` | USB kimliği: 0 = Warthog 044f:0402, 1 = T.Flight Hotas One 044f:b68d (kaydedilir, yeniden başlar) |
| `D` | Demo modu: seri port yok, sadece joystick; Pico 6 sn'lik daireyi kendisi çizer (20 sn daire, 5 sn merkez). Çıkış: BOOTSEL 3 sn |
| `H` | Sadece-HID modu: seri port yok; komutlar HID raporlarıyla gelir (`axis_sweep.py --hid`). Çıkış: `--hid usb-mode` veya BOOTSEL 3 sn |
| `R` | UF2 bootloader'a yeniden başlat |

Sadece `I`, `T`, `W`, `U`, `R` ve hatalar cevap üretir. HID raporu sadece değer değişince gönderilir (1 ms polling).

**Güvenlik (v1.6.0+):** `P`, `H`, `D`, `U`, `R` ayar kaydeder veya yeniden başlatır. HID raporu ve UDP üzerinden başına `!` gerekir (`!U`, `!P 0`); seri portta isteğe bağlı. `axis_sweep.py` bunu kendisi ekler. Wi-Fi modunda bir cihaz gönderirken (son 3 sn içinde) başka IP'lerden gelen paketler yok sayılır.

## Kaynaktan derleme (Linux veya Mac)

```bash
git clone --branch 2.2.0 https://github.com/raspberrypi/pico-sdk.git
cd pico-sdk && git submodule update --init lib/tinyusb lib/cyw43-driver lib/lwip && cd ..
export PICO_SDK_PATH=$PWD/pico-sdk
cmake -S . -B build -G Ninja && cmake --build build
# çıktı: build/headlink_pico_joystick.uf2
```

Araç zinciri: `arm-none-eabi-gcc` (Mac: `brew install --cask gcc-arm-embedded`), CMake, Ninja.

## Dosyalar

- `src/usb_descriptors.c` — Warthog kimliği ve 105 baytlık düzeltilmiş HID tanımlayıcısı (X max `27 FF FF 00 00`)
- `src/main.c` — protokol, zaman aşımı, LED, mod geçişi
- `src/wifi_link.c` — Wi-Fi bağlantı + UDP
- `src/config_store.c` — flash'ın son sektöründe ayarlar
- `tools/axis_sweep.py` — test aracı
- `tools/hid_monitor.py` — Mac tarafında HID rapor hızını/boşluklarını ölçer (ek paket gerekmez)
- `tools/machid.py` — macOS IOKit HID erişimi, kilitlemeden (GFN okumaya devam eder)
- `tools/make_reset_uf2.py` / `prebuilt/reset_settings.uf2` — kayıtlı ayarları sıfırlar (BOOTSEL ile takıp kopyala)
- `prebuilt/headlink_pico_joystick.uf2` — hazır firmware
