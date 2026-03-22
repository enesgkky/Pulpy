<p align="center">
  <img src="Pulpy-Logo.png" alt="Pulpy Logo" width="200">
</p>

<h1 align="center">Pulpy</h1>

<p align="center">
  <strong>Web uygulamalarini yerel masaustu uygulamalarina donusturun</strong>
</p>

<p align="center">
  <a href="#ozellikler">Ozellikler</a> •
  <a href="#hizli-baslangic">Hizli Baslangic</a> •
  <a href="#desteklenen-frameworkler">Frameworkler</a> •
  <a href="#bridge-api">Bridge API</a> •
  <a href="#ornekler">Ornekler</a> •
  <a href="#katki-sağlama">Katki</a>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/versiyon-0.1.0--beta-orange" alt="Versiyon">
  <img src="https://img.shields.io/badge/lisans-Apache%202.0-blue" alt="Lisans">
  <img src="https://img.shields.io/badge/C%2B%2B-17-blue" alt="C++17">
  <img src="https://img.shields.io/badge/macOS-hazir-green" alt="macOS">
  <img src="https://img.shields.io/badge/Windows-planli-lightgrey" alt="Windows">
  <img src="https://img.shields.io/badge/Linux-planli-lightgrey" alt="Linux">
</p>

<p align="center">
  <a href="README.md">English</a> | Turkce
</p>

---

Pulpy, web uygulamalari icin hafif ve platformlar arasi bir masaustu uygulama paketleyicisidir. Web uygulamanizi (React, Vue, Angular veya saf HTML/CSS/JS) yerel bir WebView penceresine sarar ve JavaScript uzerinden dosya sistemi, pano, bildirimler gibi isletim sistemi seviyesindeki ozelliklere erisim saglayan bir kopru (bridge) sunar.

Pulpy iki paketleme modunu destekler:
- **Statik Mod** — Vite, Webpack vb. ile olusturulmus SPA'lar icin
- **Sunucu Modu (SSR)** — Next.js SSR ve Nuxt SSR gibi sunucu tarafinda render edilen uygulamalar icin, gomulu Node.js calisma zamani ile birlikte

> **Beta Bildirimi:** Pulpy su anda beta asamasindadir (v0.1.0). macOS tam olarak desteklenmektedir. Windows ve Linux destegi planlanmaktadir.

## Ozellikler

- **Interaktif Sihirbaz** — Paketleme surecinde size adim adim rehberlik eden CLI sihirbazi
- **Otomatik Algilama** — Framework, bundler, uygulama adi, versiyon ve ikonu otomatik olarak algilar
- **Statik ve SSR Destegi** — Hem statik SPA'lari hem de sunucu tarafinda render edilen uygulamalari paketler
- **Yerel Bridge API** — JavaScript uzerinden dosya sistemi, pano, bildirimler, pencere kontrolleri ve diyaloglara erisim
- **Ortam Degiskenleri** — Derleme zamani enjeksiyonu (statik) ve calisma zamani yukleme (SSR) ile `.env` dosya destegi
- **DevKit** — Hata ayiklama icin yerlesik gelistirici konsolu (Cmd+Shift+L)
- **CORS Proxy** — Yerlesik capraz kaynak istek yonetimi
- **DMG Yukleyici** — macOS uzerinde dagitima hazir `.app` paketleri ve `.dmg` yukleyicileri olusturur
- **Derleme Gecmisi** — Tum derlemelerinizi `~/.pulpy/builds/` dizininde takip eder

## Hizli Baslangic

### On Kosullar

- macOS 12+ (su an icin)
- Xcode Komut Satiri Araclari
- CMake 3.16+

### Kaynaktan Derleme

```bash
git clone https://github.com/enesgkky/Pulpy.git
cd Pulpy
mkdir -p build && cd build
cmake ..
make
```

`pulpy` calistirilabilir dosyasi `build/` dizininde olusacaktir.

### Uygulamanizi Paketleyin

```bash
# Interaktif sihirbaz
./build/pulpy pack

# Veya bayraklarla
./build/pulpy pack \
  --input ./uygulamam/dist \
  --framework react \
  --bundler vite \
  --platform macos
```

### Gelistirici Onizleme

```bash
./build/pulpy dev --input ./uygulamam/dist
```

## CLI Kullanimi

```
pulpy                           Pulpy masaustu arayuzunu ac
pulpy pack                      Interaktif paketleme sihirbazi
pulpy pack [bayraklar]          Acik yapilandirma ile paketle
pulpy dev --input <yol>         Gelistirici modunda onizle
pulpy history                   Derleme gecmisini goruntule
pulpy --version                 Versiyonu goster
pulpy --help                    Yardimi goster
```

### Paketleme Bayraklari

| Bayrak | Aciklama |
|--------|----------|
| `--input, -i <yol>` | Derleme cikti dizini |
| `--framework <ad>` | `react`, `vue`, `angular`, `vanilla` |
| `--bundler <ad>` | `vite`, `next-static`, `next-ssr`, `nuxt-static`, `nuxt-ssr`, `angular-cli`, `angular-universal`, `tanstack-start`, `webpack`, `none` |
| `--platform <ad>` | `macos`, `windows`, `linux` (virgulla ayrilmis) |
| `--output, -o <yol>` | Cikti dizini |
| `--icon <yol>` | Uygulama ikonu yolu (PNG) |
| `--fullscreen` | Uygulamayi tam ekran modunda ac |
| `--devkit` | Gelistirici Kitini Etkinlestir (Log Konsolu) |

## Desteklenen Frameworkler

| Framework | Bundler'lar |
|-----------|-------------|
| React | Vite, Next.js (Statik/SSR), Webpack |
| Vue | Vite, Nuxt (Statik/SSR), Webpack |
| Angular | Angular CLI, Angular Universal |
| Vanilla | Vite, Webpack, Yok |

## Bridge API

Pulpy, web uygulamanizin JavaScript baglamina global bir `pulpy` nesnesi enjekte ederek yerel isletim sistemi ozelliklerine erisim saglar.

### Dosya Sistemi

```javascript
await pulpy.fs.readFile("/dosya/yolu")
await pulpy.fs.writeFile("/dosya/yolu", "icerik")
await pulpy.fs.exists("/dosya/yolu")
await pulpy.fs.readDir("/dizin/yolu")
```

### Pencere

```javascript
await pulpy.window.setTitle("Uygulamam")
await pulpy.window.setSize(1024, 768)
await pulpy.window.minimize()
await pulpy.window.toggleFullscreen()
```

### Pano

```javascript
await pulpy.clipboard.read()
await pulpy.clipboard.write("Pulpy'den merhaba!")
```

### Bildirimler

```javascript
await pulpy.notification.send("Baslik", "Bildirim metni")
```

### Sistem

```javascript
await pulpy.system.platform()   // "macos", "windows", "linux"
await pulpy.system.version()    // Pulpy versiyon bilgisi
```

### Diyaloglar

```javascript
await pulpy.dialog.openFolder()
await pulpy.dialog.openFile()
```

## Ornekler

Ornek uygulamalar icin [`examples/`](examples/) dizinine goz atin.

### Hello World

Bridge API'yi gosteren basit bir demo:

```bash
./build/pulpy dev --input ./examples/hello-world
```

## Proje Yapisi

```
Pulpy/
├── CMakeLists.txt              # Derleme yapilandirmasi
├── include/pulpy/              # Genel baslik dosyalari
│   ├── app.h
│   ├── bridge.h
│   ├── config.h
│   ├── packager.h
│   ├── version.h.in
│   └── window.h
├── src/
│   ├── cli/                    # CLI giris noktasi ve sihirbaz
│   ├── core/                   # Uygulama mantigi, yapilandirma, algilama
│   ├── bridge/                 # JS <-> Yerel kopru
│   ├── platform/               # Platforma ozel uygulamalar
│   │   ├── macos/              # macOS (Cocoa + WebKit)
│   │   ├── windows/            # Windows (WebView2) — planli
│   │   └── linux/              # Linux (GTK3 + WebKit2) — planli
│   └── runtime/                # Gomulu calisma zamani dosyasi
├── assets/                     # Varsayilan uygulama ikonlari
└── examples/                   # Ornek uygulamalar
```

## Platform Destegi

| Platform | Pencere | Bridge | Paketleme | Durum |
|----------|---------|--------|-----------|-------|
| macOS | Tam | Tam | .app, .dmg | **Hazir** |
| Windows | Taslak | — | — | Planli |
| Linux | Taslak | — | — | Planli |

## Derleme

### macOS

```bash
mkdir -p build && cd build
cmake ..
make
```

### Windows (Planli)

NuGet veya vcpkg uzerinden WebView2 SDK gerektirir.

### Linux (Planli)

GTK3 ve WebKit2GTK-4.0 gerektirir:

```bash
sudo apt install libgtk-3-dev libwebkit2gtk-4.0-dev
```

## Yapay Zeka Destekli Gelistirme

Bu proje, LLM tabanli kodlama asistanlari (Claude, Copilot, Cursor vb.) icin tasarlanmis kapsamli bir referans olan [`llms.txt`](llms.txt) dosyasi icermektedir. Dosya; mimari harita, sinif iliskileri, bridge modul spesifikasyonlari, dosya aciklamalari, tasarim kaliplari ve bu kod tabani uzerinde verimli calisabilmek icin gereken onemli uyarilari icerir.

Katki saglamak icin bir yapay zeka asistani kullaniyorsaniz, baglam icin onu `llms.txt` dosyasina yonlendirin.

## Katki Saglama

Katkilarinizi bekliyoruz! Nasil yardimci olabilirsiniz:

1. Depoyu fork'layin
2. Bir ozellik dali olusturun (`git checkout -b ozellik/harika-ozellik`)
3. Degisikliklerinizi commit'leyin (`git commit -m 'Harika ozellik ekle'`)
4. Dali push'layin (`git push origin ozellik/harika-ozellik`)
5. Bir Pull Request acin

### Yardim Gereken Alanlar

- Windows platform uygulamasi (WebView2)
- Linux platform uygulamasi (GTK3 + WebKit2)
- Ek framework/bundler destegi
- Testler ve dokumantasyon

## Lisans

Bu proje Apache Lisansi 2.0 kapsaminda lisanslanmistir — detaylar icin [LICENSE](LICENSE) dosyasina bakin.

```
Telif Hakki 2026 Enes Gokkaya ve Pulpy Katkilcilari
```
