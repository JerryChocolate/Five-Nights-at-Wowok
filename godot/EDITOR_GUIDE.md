# Panduan Edit Manual — Five Nights at Wowok (Godot 4.7)

Panduan cepat: **"Kalau mau edit X → buka file Y di Godot Editor"**.

---

## 1. Balancing, Malam 1–6, Layar Kematian & Audio (`res://data/`)
Klik langsung file `.tres` di FileSystem Godot lalu ubah angkanya di panel **Inspector**:

| Yang ingin diedit | File yang dibuka |
|---|---|
| Durasi malam, power drain, regen HP, ukuran magazin/cadangan pistol, HP Boss, napas loker, daftar objektif | `res://data/game_config.tres` |
| Pengaturan per malam (tanggal, lore tag, mode Normal/FPS/Aftermath, redup & warna tint lampu, `tape_wear`, audio & subtitle telepon) | `res://data/nights/night_1.tres` s/d `night_6.tres` |
| Nama killer, tips kematian, poster Game Over, gambar jumpscare (termasuk 2-frame Jokowi & 2-stage Night 6), audio jumpscare | `res://data/death_screens.tres` |
| Musik menu, ambience, chase loop, stinger, alert cue, power down/up, klik UI, dering & handset telepon | `res://data/audio_cues.tres` |

---

## 2. Layar Menu & Jumpscare (`res://scenes/ui/`)
Buka di **2D Editor** Godot untuk geser posisi, ubah font, warna, margin, atau parameter shader CRT:

| Layar | File Scene | Catatan Edit |
|---|---|---|
| Menu Utama | `res://scenes/ui/title_menu.tscn` | Edit gaya tombol di `%NavButtonTemplate`, teks judul di `%TitleTop`/`%TitleBottom`, shader flicker di `%BgRect`, CRT di `%CRTOverlay`. |
| Menu Jeda & Menang | `res://scenes/ui/generic_menu.tscn` | Template seragam untuk Pause & Victory. |
| Layar Game Over | `res://scenes/ui/death_screen.tscn` | Poster full-bleed, `%EntityNameLabel`, `%DirectiveLabel`, `%SlamSFX`, `%TickSFX`. |
| Pengaturan | `res://scenes/ui/settings_menu.tscn` | Tombol grafis, 5 slider, toggle fotosensitif, tombol kembali. |
| Overlay Jumpscare | `res://scenes/ui/jumpscare_overlay.tscn` | Atur durasi, amplitudo goyangan, dan warna kilatan di Inspector node root `JumpscareOverlay`. |
| Shader CRT Overlay | `res://shaders/ui_crt_overlay.gdshader` | Uniform `scanline_strength`, `noise_strength`, `glitch_strength`, `vignette_strength`. |

---

## 3. HUD, CCTV & Pager 3D
| Komponen | File Scene | Yang bisa diedit |
|---|---|---|
| HUD Gameplay (Normal, Malam 5 FPS, Malam 6 Aftermath) | `res://scenes/hud.tscn` | Semua node nyata: `SafeMargin`, `RealtimeClockOverlay`, `PhoneTranscriptBar`, `Night5FPSHud` (Crosshair, Hitmarker, BossHPPanel, WeaponAmmoPanel, LowHPWarning, SiegeHUDStrip), `Night6AftermathHUD` (N6TopPanel, N6BurnBox). |
| Tablet CCTV | `res://scenes/cctv.tscn` | Layout monitor, minimap, tombol kamera, plus warna/energi/jangkauan senter & audio CCTV di Inspector root `CCTV`. |
| Pager / HT 3D Diegetik | `res://scenes/props/pager_viewmodel.tscn` | Model 3D, lampu layar, layout 2D LCD di dalam `LCDViewport`, audio beep/klik, plus posisi/rotasi istirahat & angkat di Inspector. |

---

## 4. Map 3D, Layer Mode Malam, Kamera CCTV & Waypoint
Buka **`res://scenes/world.tscn`** di **3D Editor**:

| Bagian di `world.tscn` | Lokasi / Sub-Scene | Cara Edit |
|---|---|---|
| Prop Meja Pos 1991 (Telepon & Memo) | `Pos1991Props` (`res://scenes/world_layers/pos_1991_props.tscn`) | Geser `DeskPhone` atau edit teks `MemoText` (`Label3D`). |
| Layer Malam 5 (Siege & 6 Kotak Amunisi 9mm) | `Night5SiegeLayer` (`res://scenes/world_layers/night5_siege_layer.tscn`) | Nyalakan ikon mata di Editor untuk melihat; geser `AmmoBox_0..5` atau ubah jumlah tentara (`total_troops_config`) di node `OfficeSiege`. |
| Layer Malam 6 (4 Bukti, Gerbang Keluar, Abu, Aura Merah) | `Night6AftermathLayer` (`res://scenes/world_layers/night6_aftermath_layer.tscn`) | Nyalakan ikon mata; geser `Evidence_*`, `ExitGate_LobiGaruda`, partikel abu, atau lampu aura merah. |
| 8 Kamera CCTV | `CCTVCameras/Cam1..8` (`CCTVCameraPoint`) | Klik kamera lalu tekan **Preview** di 3D Viewport untuk cek sudut pandang; ubah `cam_title`, `cam_short`, `room_center`, `room_half_extents` di Inspector. |
| 69 Titik Navigasi & Patroli | `NavWaypoints/WP_*` (`NavWaypoint`) | Bola hijau = patroli, kuning = generator, biru = transit. Ubah `wp_id`, `is_patrol`, `is_generator`, `connect_to` langsung di Inspector. |
| Kabut & Lingkungan Malam 6 | Inspector node root `World` | Grup **Night 6 Environment** (`n6_fog_color`, `n6_fog_density`, `n6_ambient_color`, `n6_volumetric_fog_density`) & **Standalone F6 Editor Test** untuk tes cepat tekan F6! |

---

## 5. Karakter, Musuh & Senjata
| Entitas | Scene | Properti Utama di Inspector |
|---|---|---|
| Player | `res://scenes/player.tscn` | `walk_speed`, `sprint_speed`, `crouch_speed`, `max_stamina`, `base_fov`/`zoom_fov`/`sprint_fov`, `flashlight_energy`, `custom_gun_model`, `pager_viewmodel_scene`, audio override. |
| Prabowo (Wowok) | `res://scenes/enemy.tscn` | `freeze_ai`, `use_3d_head_instead_of_photo`, `custom_body_model`, `patrol_speed_mult`, `chase_speed_mult`, `boss_shoot_cd_min/max`, 4 slot audio custom. |
| Jokowi | `res://scenes/jokowi.tscn` | `speed_multiplier_over_player_sprint`, `door_smash_radius`, `catch_radius`, `repath_interval`, audio override. |
| Entitas Malam 6 | `res://scenes/aftermath_entity.tscn` | `entity_display_name`, sprite idle/run custom, audio hum/whisper/footstep, `base_stalk_speed`, `hunt_speed`, `stare_detect_distance`, `blindspot_teleport_cooldown`. |
| Tentara Malam 5 (Rusdi) | `res://scenes/siege_soldier.tscn` | `roam_speed`, `sight_range`, `round_interval`, model & pistol custom, audio tembak/langkah. |
| Telepon Meja | `res://scenes/props/desk_phone.tscn` | Audio dering & briefing custom per malam (override `night_*.tres`). |
| Debug & Quick Test | `res://scenes/main.tscn` (node `Main`) | `skip_menu_to_night`, `unlock_all_nights_debug`, `infinite_power_debug`, `god_mode_debug`, plus override `.tres` dan audio. |
