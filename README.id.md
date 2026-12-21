<p align="center">
  <img src="docs/notchmac/logo.gif" width="128" alt="Logo notchmac: maskot Claude di bawah notch" />
</p>

<h1 align="center">notchmac</h1>

<p align="center">
  Notch MacBook-mu jadi dashboard: statistik sistem, aktivitas Claude Code, timer Pomodoro, mini game,
  riwayat clipboard, dan maskot pixel yang bereaksi ke semuanya.<br />
  <a href="README.md">English</a>
</p>

<p align="center">
  <img src="docs/notchmac/tab-stats.png" width="700" alt="notchmac terbuka di tab Stats" />
</p>

notchmac dibangun di atas [Boring Notch](https://github.com/TheBoredTeam/boring.notch), yang sudah
mengubah notch jadi pemutar musik, kalender, dan rak file. notchmac mempertahankan semua itu dan
menambahkan lima tab, maskot, serta fitur meeting dan cuaca. README asli Boring Notch ada di
[docs/BORING_NOTCH_README.md](docs/BORING_NOTCH_README.md).

## Notch tertutup

Maskot tinggal di sisi kanan notch, dan cincin Pomodoro di sisi kiri saat timer berjalan. Keduanya
tidak membuat notch lebih lebar daripada wajah bawaan Boring Notch, jadi ikon menu bar tetap
terlihat.

| | |
| --- | --- |
| <img src="docs/notchmac/pill-idle.png" width="300" /> | **Santai.** Berkedip dan matanya mengikuti kursor. |
| <img src="docs/notchmac/pill-working.png" width="300" /> | **Claude Code bekerja.** Mengetik dengan titik "berpikir". |
| <img src="docs/notchmac/pill-needs-you.png" width="300" /> | **Claude butuh kamu.** Mengangkat tangan, dan tepi notch berkedip oranye selama ada sesi yang menunggu izin atau jawabanmu. |
| <img src="docs/notchmac/pill-focus.png" width="300" /> | **Pomodoro berjalan.** Sisa menit di kiri, dan maskot membaca buku. |
| <img src="docs/notchmac/pill-lyrics.png" width="300" /> | **Musik diputar.** Baris lirik yang sedang dinyanyikan muncul di bawah notch, pas dengan lagunya. |

Ikon menu bar juga maskot yang sama, bergerak sesuai mood-nya (mengetik saat Claude bekerja, tidur
saat sepi). Ikon Dock ikut beranimasi selama Settings terbuka.

<img src="docs/notchmac/menubar.gif" width="320" alt="Ikon menu bar beranimasi" />

## Tab

Header juga menampilkan **cuaca** (Open-Meteo, dari perkiraan lokasimu) di samping ikon pengaturan
dan baterai.

### Home (dari Boring Notch, ditambah)

Pemutar musik dan kalender. Acara yang berisi link Zoom, Google Meet, Teams, Webex, Slack huddle,
Whereby, atau Jitsi mendapat tombol **Join** (biru sebelum mulai, hijau saat berlangsung), dan
maskot membunyikan lonceng satu menit sebelum meeting.

<img src="docs/notchmac/tab-music.png" width="700" alt="Pemutar musik dengan lirik sinkron" />

- **Lirik**: baris yang sedang dinyanyikan, sinkron dengan lagu (dari [LRCLIB](https://lrclib.net)).
  Tampilkan atau sembunyikan lewat tombol 💬, klik kanan di notch, atau Settings → Media.
- **Detail album**: arahkan kursor ke cover, cover membesar dan berkilau, lalu berputar menampilkan
  nama album, tahun, genre, nomor lagu, dan label (dari iTunes Search API).

<img src="docs/notchmac/album-details.png" width="700" alt="Cover berputar menampilkan detail album saat di-hover" />

### Stats

<img src="docs/notchmac/tab-stats.png" width="700" alt="Tab Stats" />

- **Baterai**: persentase, daya mengecas, watt charger, kapasitas maksimal, jumlah siklus, dan
  seberapa panas Mac (suhu chip dan baterai, lihat di bawah)
- **CPU / GPU**: beban dengan grafik 60 detik, nama chip, jumlah core GPU
- **RAM / Disk**: memori terpakai dan sisa ruang disk
- **Net**: kecepatan unduh/unggah saat ini dan **speed test** memakai `networkQuality` bawaan
  Apple (server Apple, sekitar 20 detik, hanya saat diklik)

#### Suhu

Kartu Baterai memberi tahu Mac-mu sedang dingin atau panas: suhu chip dan labelnya di pojok, dan
saat memakai baterai, suhu chip dan baterai di baris bawahnya.

<img src="docs/notchmac/temp-states.png" width="700" alt="Kartu Baterai saat dingin, hangat, panas, dan kritis" />

| Status | Kapan | Yang terjadi |
|---|---|---|
| **Cool** (dingin) | chip di bawah 60 °C | Termometer salju biru, kartu tenang. |
| **Warm** (hangat) | 60 sampai 79 °C (baterai 40 °C+) | Kuning. Panas naik pelan dari bawah dan angka suhunya berdenyut. |
| **Hot** (panas) | 80 sampai 94 °C (baterai 45 °C+) | Oranye. Termometer bergetar, tepi kartu menyala, dan panas naik lebih cepat. |
| **Critical** (kritis) | 95 °C ke atas | Merah. Menyala seperti detak jantung dan panas naik cepat. |

<img src="docs/notchmac/temp-hot.gif" width="260" alt="Kartu Baterai saat panas: panas naik dan tepinya menyala" />

Labelnya juga naik kalau macOS sendiri melaporkan tekanan panas (sedang menurunkan kecepatan),
apa pun angkanya. Suhu dibaca dari sensor bawaan Mac tanpa hak admin; kalau suatu Mac tidak
menyediakannya, kartu memakai status panas macOS saja.

### Claude

<img src="docs/notchmac/tab-claude.png" width="700" alt="Tab Claude" />

- Sesi Claude Code (CLI dan tab Code di app Claude): **RUNNING**, **NEEDS YOU** (dengan alasan dari
  Claude Code sendiri), atau **IDLE**, beserta model dan sisa context window. Batas 200K / 1M
  mengikuti pengaturan Claude Code-mu.
- **Klik kartu** untuk membuka sesinya: sesi dari app Claude terbuka di tab Code app Claude, sesi
  CLI membawa jendela Terminal / VS Code-nya ke depan.
- Kartu **Claude app** menunjukkan apakah app sedang terbuka atau dipakai. Token chat disimpan di
  server Anthropic, bukan di Mac, jadi tidak bisa ditampilkan.

### Focus

<img src="docs/notchmac/tab-focus.png" width="700" alt="Tab Focus" />

Pomodoro: fokus 25 menit, istirahat 5 menit, istirahat panjang 15 menit setiap 4 ronde (durasi
bisa diubah di Settings). Setelah ronde fokus selesai, istirahat langsung mulai sendiri, dan timer
tetap berjalan walaupun app ditutup.

### Play

<img src="docs/notchmac/tab-game.png" width="700" alt="Claude Run" />

**Claude Run**: lompati bug dengan klik, <kbd>Spasi</kbd>, atau <kbd>↑</kbd>. Makin lama makin
cepat, dan nanti muncul bug bertumpuk serta bug terbang. Skor terbaik disimpan.

### Clip

<img src="docs/notchmac/tab-clip.png" width="700" alt="Riwayat clipboard dan to-do" />

10 teks terakhir yang kamu salin (klik untuk menyalin lagi) dan daftar to-do singkat. Semua
disimpan di Mac; salinan yang ditandai rahasia oleh password manager tidak pernah dicatat.

## Maskot

<img src="docs/notchmac/mascot-moods.png" width="700" alt="Mood maskot" />

| Situasi | Reaksi maskot |
| --- | --- |
| Claude Code bekerja / selesai | mengetik / melompat dengan kilau |
| Claude menunggu izin atau jawabanmu | mengangkat tangan dengan tanda "?" |
| Context sesi yang berjalan hampir penuh | perut menggembung, bar merah penuh |
| Ronde fokus Pomodoro | membaca buku |
| Meeting mulai sebentar lagi | membunyikan lonceng |
| CPU sibuk / baterai lemah | berkeringat / lesu |
| Charger dicolok / baterai penuh | melompat dengan hati / menampilkan baterai penuh |
| Headphone tersambung | berjoget memakai headphone |
| Mac bangun dari sleep | melambai |
| Volume maksimal / dimute | menutup telinga / "sstt" |
| Kursor digoyangkan di dekatnya | tertawa geli |
| 90 detik tanpa aktivitas | tertidur (dan bangun saat kursor mendekat) |

<img src="docs/notchmac/mascot-extras.png" width="700" alt="Topi musiman, waktu, dan aksesori level" />

Di bulan Desember maskot memakai topi Santa dan saat Tahun Baru topi pesta. Pagi hari dia minum
kopi, larut malam dia menguap, dan saat hujan dia memegang payung. Maskot mendapat XP (+2 per tugas
Claude yang selesai, +5 per ronde Pomodoro, +3 per rekor Claude Run) dan membuka dasi kupu-kupu
(Lv 3), kacamata hitam (Lv 5), dan mahkota (Lv 10).

## Pengaturan

Settings → General punya tombol untuk setiap tab, maskot, suara maskot, cuaca, dan durasi Pomodoro,
serta menampilkan level maskot.

## Build

Butuh Xcode. Dari folder repo:

```bash
xcodebuild -project boringNotch.xcodeproj -scheme boringNotch -configuration Release build
```

Atau buka `boringNotch.xcodeproj` dan jalankan scheme `boringNotch`. Nama app-nya **notchmac**.

## Data dan privasi

- Aktivitas Claude dibaca dari file milik Claude Code di `~/.claude` (transcript dan status sesi)
  dan `~/Library/Application Support/Claude/claude-code-sessions`. Tidak ada yang dikirim ke mana pun.
- Riwayat clipboard dan to-do disimpan lokal (UserDefaults).
- Cuaca mengirim koordinat yang dibulatkan ke sekitar 1 km ke Open-Meteo; speed test hanya
  menghubungi server Apple saat diklik.
- Lirik dan detail album mengirim judul, artis, dan album lagu yang diputar ke LRCLIB dan iTunes
  Search API milik Apple. Matikan lirik untuk menghentikan pencarian ke LRCLIB.

## Kredit

Dibangun di atas [Boring Notch](https://github.com/TheBoredTeam/boring.notch) oleh TheBoredTeam,
berlisensi [GNU GPL v3](LICENSE); notchmac memakai lisensi yang sama. Tidak berafiliasi dengan atau
didukung oleh Anthropic; "Claude" dan "Claude Code" adalah merek dagang Anthropic, dan maskotnya
adalah fan art dari maskot Claude Code. Screenshot tab Stats, Claude, dan Clip memakai data contoh.

Ada juga versi Windows: [notchwin](https://github.com/denisans/notchwin).
