# Lampiu dan kamera Godot

Gunakan mode ini untuk menguji deteksi kendaraan pada citra sintetis. Empat kamera mengirim gambar ke detektor Lampiu yang sama. Setiap hasil per arah berisi kotak, nama kelas, confidence, jumlah kendaraan, skor PCU dan usulan durasi hijau dalam detik (`green`). Penghitung waktu dan fase berjalan di Godot. Panel Lampiu menampilkan status dari frame kamera terakhir, sehingga ada jeda inferensi.

Di ARGUS, **A** memilih adaptif atau waktu tetap untuk siklus berikutnya. Saat Lampiu aktif, tekan **0** untuk mengulang dari antrean awal dan segera mencoba adaptif. Godot menunggu hingga lima hasil baru atau delapan detik saat mengulang dalam mode adaptif. Jika usulan tidak tersedia, siklus memakai 30 detik hijau per arah. Usulan memakai fungsi alokasi Lampiu dengan total 120 detik dan batas 10–40 detik per arah. Kendali ini hanya untuk simulasi 3D.

## Menjalankan ARGUS yang sudah terpasang

1. Jalankan scene Mirota di Godot dengan **F5**, lalu tekan **L** sekali dan tunggu sampai muncul **Lampiu aktif**. Hanya satu jendela Lampiu yang perlu dibuka.
2. Pilih **3** untuk barat, **4** utara, **5** timur atau **6** selatan. Semua kamera tetap dikirim ketika tampilan utama berubah.
3. Tekan **N** untuk mengganti tingkat noise pada keempat kamera. **B** menyembunyikan kotak tanpa menghentikan deteksi. **V** menampilkan atau menyembunyikan kendaraan contoh.
4. Di Lampiu, klik **Rekam**, tunggu beberapa detik lalu pilih **CSV Mentah**. Simpan hasil sebelum menutup Lampiu. Jika Godot dimulai ulang, Lampiu akan menunggu dan menyambung kembali secara otomatis.

CSV Lampiu berisi `godot_seconds` dan `godot_paused` dari status simulasi opsional. Kolom `weighted_score` pada mode ini berisi estimasi PCU dari jumlah kendaraan yang tampil. Tekan **E** di ARGUS untuk menyimpan pengukuran langsung dari kendaraan simulasi secara terpisah. Jangan menyatukan hasil lintas reset atau memasukkan sampel saat jeda.

## Memasang dari repositori

Gunakan Python 3.11 dengan Tk dan Godot 4.x. Jalur berikut sesuai dengan proyek ARGUS di Windows. Letakkan checkout Lampiu di `integrasi/Lampiu` dari root proyek Godot. Tambahkan berkas kosong `integrasi/.gdignore` agar Godot mengabaikan virtual environment dan repositori ini. Jalankan dari direktori yang berisi `project.godot`.

```powershell
py -3.11 -m venv integrasi\.venv
.\integrasi\.venv\Scripts\python.exe -m pip install -r integrasi\Lampiu\GUI\requirements-godot.txt
```

Skrip integrasi berada di `Godot/mirota` dalam repositori. Pada proyek baru, salin kedua berkas ke `res://mirota/`. Model 3D, kamera, HUD dan scene ARGUS berada di proyek Godot terpisah. Pada scene lain, tambahkan anak Node3D bernama CCTV dengan empat Camera3D perspektif bernama Utara, Timur, Selatan dan Barat. Gunakan aspek KEEP_HEIGHT. Contoh skrip root untuk menguji sambungan dan noise tanpa HUD:

```gdscript
extends Node3D

var lampiu := preload("res://mirota/lampiu.gd").new()

func _ready() -> void:
    add_child(lampiu)
    lampiu.setup($CCTV)
    $CCTV/Barat.make_current()
    lampiu.show_camera($CCTV/Barat)

func _unhandled_key_input(event: InputEvent) -> void:
    if event is InputEventKey and event.pressed and not event.echo:
        match event.keycode:
            KEY_N: lampiu.noise_next()
            KEY_L: lampiu.start_lampiu()
```

Panggil `show_camera()` setelah berganti kamera dan `invalidate()` setelah mengubah zoom atau kendaraan. Sinyal `refreshed` menandai perubahan status atau hasil pada `lampiu.results`. Untuk menjalankan manual saat Godot sedang berjalan, gunakan perintah berikut atau pilih **ARGUS • Empat CCTV Godot** di layar pemilihan sumber.

```powershell
.\integrasi\.venv\Scripts\python.exe integrasi\Lampiu\GUI\smart_traffic_jogja.py --godot
```

Jika status menunggu tetap muncul, pastikan hanya satu scene dan satu Lampiu terbuka, serta port lokal 18765 bebas sebelum scene dijalankan. Jika tombol L gagal, jalankan perintah manual di terminal untuk melihat galat. Periksa juga keberadaan `GUI/100ep.pt`. Instalasi khusus video ini tidak mencakup dependensi analisis sirene.

## Memahami hasil

- Lampiu menggunakan model 8 kelas di `GUI/100ep.pt` dan parameter inferensi GUI. Pada mode Godot, inferensi berjalan di CPU. Kotak menunjukkan satu frame. Jumlah setiap kelas memakai median bergerak hingga lima frame, dibulatkan sebelum dijumlahkan. Skor PCU mengikuti bobot simulator Lampiu.
- CSV mentah memuat `data_source=godot`, `godot_frame`, `godot_revision`, dan `godot_noise` (0 mati, 1 ringan, 2 sedang, 3 kuat). Angka noise adalah indeks preset. Amplitudo shader 0, 0.035, 0.083 dan 0.16 bersifat sintetis. Noise ditambahkan sebelum kompresi JPEG. Mode 0 masih melewati JPEG.
- Rekaman mengambil sampel per detik, sehingga nomor frame dapat meloncat atau berulang. Gunakan berkas baru tiap sesi pengujian. Hasil lama dibersihkan di Godot saat revisi berubah. Lampiu mengosongkan riwayat median pada batch dengan revisi baru dan saat sambungan diputus.
- Untuk membandingkan preset, pertahankan komposisi kendaraan, zoom, ambang confidence dan IoU. Tunggu sedikitnya lima frame baru setelah pergantian preset. Periksa hasil dengan anotasi manual, terutama motor kecil dan kendaraan yang berdempetan. Jangan menyamakan jumlah objek terdeteksi per gambar dengan volume kendaraan lewat atau penurunan kemacetan.

## Transport dan pengujian

Godot menerima satu klien TCP lokal di 127.0.0.1 port 18765. Lampiu meminta satu batch dengan `{"get":1}` diakhiri LF. Godot mengirim satu blok metadata JSON versi 1, lalu empat blok JPEG 640×360 dalam urutan Utara, Timur, Selatan, Barat. Setiap blok diawali ukuran uint32 big-endian. Maksimum lima batch per detik, bergantung pada kemampuan komputer. Lampiu mengirim balik JSON satu baris berisi frame, revision dan results. Setiap arah berisi count, pcu dan boxes berbentuk `[x1,y1,x2,y2,kelas,confidence]` dalam piksel. Tanpa klien, kamera tambahan tidak melakukan render berkala.

Uji transport Python dari root repositori dengan interpreter yang memiliki dependensi di atas.

```powershell
python -m unittest discover -s GUI -p test_godot_camera.py
```
