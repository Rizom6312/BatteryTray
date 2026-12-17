# 🔋 BatteryTray

Kablosuz mouse, oyun kolu, kulaklık gibi **bağlı cihazların şarj yüzdesini** Windows görev çubuğunda, saatin yanındaki **gizli simgeler (^)** alanının yanında gösteren hafif bir araç.

### Desteklenen cihazlar

| Cihaz | Nasıl okunuyor |
|---|---|
| **ATK / VXE / VGN** 2.4 GHz alıcılı mouse'lar (VID `0x373B`) | Alıcının özel HID kanalı (Usage Page `0xFF02`) |
| **PS4 kolu (DualShock 4)** – USB / Bluetooth | HID giriş raporu (Bluetooth'ta menüden etkinleştirilmeli) |
| **Xbox kolları** | XInput (Windows 4 kademe verir, yaklaşık) |
| Windows'un pil gösterdiği **tüm Bluetooth cihazlar** | `DEVPKEY_Bluetooth_Battery` |

- Her cihaz için ayrı bir simge → içinde yüzde yazar (`87`), altında renkli seviye çubuğu
- 🟢 %50 üstü · 🟡 %21–50 · 🔴 %20 ve altı · 🔵 şarj oluyor
- Simgeler otomatik olarak gizli simgeler menüsünden çıkarılıp görev çubuğuna sabitlenir (Windows 11)
- Simgenin üzerine gelince cihaz adı + yüzde
- Pil %20'nin altına düşünce bildirim balonu
- Sağ tık menüsü: cihaz listesi, *Şimdi yenile*, *Windows ile başlat*, *Bluetooth ayarları*, *Çıkış*
- Açık / koyu görev çubuğu temasına göre yazı rengi
- **Kurulum gerektirmez** – sadece Windows'ta hazır olan PowerShell 5.1 kullanır

## 🚀 Kullanım

1. Klasörü indir / klonla:
   ```powershell
   git clone https://github.com/Rizom6312/BatteryTray.git
   ```
2. `start.vbs` dosyasına çift tıkla (konsol penceresi açılmadan çalışır).
3. Simgeler gizli simgeler menüsüne (^) düşerse, simgeyi sürükleyip görev çubuğuna bırak
   ya da **Ayarlar → Kişiselleştirme → Görev çubuğu → Diğer sistem tepsisi simgeleri** bölümünden
   `powershell` / BatteryTray'i **Açık** yap.
4. Bilgisayar açılınca otomatik başlasın istiyorsan: simgeye sağ tık → **Windows ile başlat**.

Parametrelerle çalıştırmak için:

```powershell
powershell -STA -ExecutionPolicy Bypass -File .\BatteryTray.ps1 -IntervalSeconds 30 -LowThreshold 15
```

| Parametre          | Varsayılan | Açıklama                              |
|--------------------|-----------:|---------------------------------------|
| `-IntervalSeconds` | `60`       | Yenileme aralığı (saniye)             |
| `-LowThreshold`    | `20`       | Uyarı verilecek pil yüzdesi           |

## ⚙️ Nasıl çalışıyor?

Windows, Bluetooth cihazların pil seviyesini `DEVPKEY_Bluetooth_Battery`
(`{104EA319-6EE2-4701-BD47-8DDBF425BBE5} 2`) özelliğinde tutar – *Ayarlar → Bluetooth ve cihazlar*
ekranında gördüğün yüzde de buradan gelir. Script, bağlı `BTHLE` / `BTHENUM` cihazlarında bu değeri
okur ve `System.Windows.Forms.NotifyIcon` ile her cihaz için yüzde yazılı bir simge çizer.

## ⚠️ Bilinen sınırlamalar

- Sadece **Windows'un kendisinin pil yüzdesini görebildiği** cihazlar listelenir. Ayarlar'daki
  Bluetooth ekranında yüzde görünmüyorsa burada da görünmez.
- **Diğer USB alıcılı mouse'lar** (Logitech Unifying/Bolt, Razer HyperSpeed vb.) pil bilgisini
  kendi özel protokolleriyle verir; şimdilik sadece ATK/VXE/VGN destekleniyor.
- **PS4 kolu Bluetooth ile bağlıyken** pil bilgisini göndermesi için genişletilmiş moda alınması gerekir
  (sağ tık → *PS4 kolu pilini oku*). Steam / DS4Windows olmadan oynanan bazı eski oyunlar bu modda kolu
  görmeyebilir; kolu kapatıp açınca normale döner.
- Bazı kulaklıklar pil yüzdesini sadece 10'ar 10'ar (%10, %20...) bildirir.

## 📁 Dosyalar

```
BatteryTray/
├── BatteryTray.ps1   # Ana uygulama
├── BatteryHid.cs     # ATK mouse / PS4 / Xbox kolu pil okuyucu (HID)
├── start.vbs         # Penceresiz başlatıcı
├── README.md
├── LICENSE
└── .gitignore
```

## 📄 Lisans

[MIT](LICENSE)
