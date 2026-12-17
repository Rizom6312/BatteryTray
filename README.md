# 🔋 BatteryTray

Kablosuz mouse, klavye, kulaklık gibi **bağlı Bluetooth cihazlarının şarj yüzdesini** Windows görev çubuğunda, saatin yanındaki **gizli simgeler (^)** alanının yanında gösteren hafif bir araç.

- Her cihaz için ayrı bir simge → içinde yüzde yazar (`87`), altında renkli seviye çubuğu
- 🟢 %50 üstü · 🟡 %21–50 · 🔴 %20 ve altı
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
- **USB alıcılı (dongle) mouse'lar** (Logitech Unifying/Bolt, Razer HyperSpeed vb.) pil bilgisini
  üreticinin kendi yazılımı üzerinden verir; Windows'a göstermez. Bu cihazlar için Logitech G HUB /
  Options+, Razer Synapse gibi uygulamalar gerekir.
- Bazı kulaklıklar pil yüzdesini sadece 10'ar 10'ar (%10, %20...) bildirir.

## 📁 Dosyalar

```
BatteryTray/
├── BatteryTray.ps1   # Ana uygulama
├── start.vbs         # Penceresiz başlatıcı
├── README.md
├── LICENSE
└── .gitignore
```

## 📄 Lisans

[MIT](LICENSE)
