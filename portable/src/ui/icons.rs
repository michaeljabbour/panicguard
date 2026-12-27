//! Pictures for apps, from the system, read off to the side so a slow disk never holds up a frame. Without one, the app gets its first letter.
use crate::state::AppView;
use eframe::egui::{self, ColorImage, TextureHandle, TextureId};
use std::{collections::HashMap, sync::mpsc::{channel, Receiver, Sender}};

#[derive(Default)] pub struct Icons { have: HashMap<String, Option<(TextureHandle, TextureHandle)>>, ask: Option<Sender<String>>, got: Option<Receiver<(String, Option<ColorImage>)>> }
impl Icons {
    /// The icon in colour, or in gray when the app is paused.
    pub fn get(&mut self, ctx: &egui::Context, a: &AppView) -> Option<TextureId> {
        let exe = a.exe.as_ref()?; if let Some(rx) = &self.got { while let Ok((k, img)) = rx.try_recv() { let v = img.map(|i| { let gray = ColorImage::new(i.resolution(), i.pixels().iter().map(|p| { let l = ((p.r() as u32 * 3 + p.g() as u32 * 6 + p.b() as u32) / 10) as u8; egui::Color32::from_rgba_premultiplied(l, l, l, p.a()).gamma_multiply(0.7) }).collect()); (ctx.load_texture(&k, i, Default::default()), ctx.load_texture(format!("{k} gray"), gray, Default::default())) }); self.have.insert(k, v); } }
        if let Some(i) = self.have.get(exe) { return i.as_ref().map(|i| if a.paused { i.1.id() } else { i.0.id() }) }
        let ask = self.ask.get_or_insert_with(|| { let (tx, rx) = channel::<String>(); let (back, got) = channel(); self.got = Some(got); let ctx = ctx.clone(); std::thread::spawn(move || while let Ok(k) = rx.recv() { let i = find(&k); if back.send((k, i)).is_err() { return } ctx.request_repaint(); }); tx });
        ask.send(exe.clone()).ok(); self.have.insert(exe.clone(), None); None
    }
}
#[cfg(windows)] fn find(exe: &str) -> Option<ColorImage> {
    use windows_sys::Win32::{Graphics::Gdi::{CreateCompatibleDC, DeleteDC, DeleteObject, GetDIBits, BITMAPINFO, BITMAPINFOHEADER, DIB_RGB_COLORS}, UI::{Shell::ExtractIconExW, WindowsAndMessaging::{DestroyIcon, GetIconInfo, ICONINFO}}};
    const N: usize = 32; let w: Vec<u16> = exe.encode_utf16().chain([0]).collect();
    unsafe {
        let mut icon = std::ptr::null_mut(); if ExtractIconExW(w.as_ptr(), 0, &mut icon, std::ptr::null_mut(), 1) == 0 || icon.is_null() { return None }
        let mut info: ICONINFO = std::mem::zeroed(); let mut px = vec![0u8; N * N * 4]; let mut ok = false;
        if GetIconInfo(icon, &mut info) != 0 { let dc = CreateCompatibleDC(std::ptr::null_mut()); let mut b: BITMAPINFO = std::mem::zeroed(); b.bmiHeader = BITMAPINFOHEADER { biSize: std::mem::size_of::<BITMAPINFOHEADER>() as u32, biWidth: N as i32, biHeight: -(N as i32), biPlanes: 1, biBitCount: 32, ..std::mem::zeroed() };
            ok = !info.hbmColor.is_null() && GetDIBits(dc, info.hbmColor, 0, N as u32, px.as_mut_ptr().cast(), &mut b, DIB_RGB_COLORS) == N as i32; DeleteDC(dc); if !info.hbmColor.is_null() { DeleteObject(info.hbmColor); } DeleteObject(info.hbmMask); }
        DestroyIcon(icon); if !ok || px.chunks(4).all(|p| p[3] == 0) { return None }      // very old icons have no transparency of their own
        for p in px.chunks_mut(4) { p.swap(0, 2) } Some(ColorImage::from_rgba_unmultiplied([N, N], &px))
    }
}
/// The menu entry that starts this program names its icon. Only PNG is read; most desktops ship those beside the drawings.
#[cfg(target_os = "linux")] fn find(exe: &str) -> Option<ColorImage> {
    use std::{fs, path::{Path, PathBuf}}; let base = Path::new(exe).file_name()?.to_str()?; let home = std::env::var("HOME").unwrap_or_default();
    let roots: Vec<PathBuf> = [format!("{home}/.local/share"), "/usr/local/share".into(), "/usr/share".into(), format!("{home}/.local/share/flatpak/exports/share"), "/var/lib/flatpak/exports/share".into(), "/var/lib/snapd/desktop".into()].into_iter().map(PathBuf::from).collect();
    let name = roots.iter().flat_map(|r| fs::read_dir(r.join("applications")).into_iter().flatten().flatten()).filter(|e| e.path().extension().is_some_and(|x| x == "desktop")).find_map(|e| { let t = fs::read_to_string(e.path()).ok()?; let get = |k: &str| t.lines().find_map(|l| l.strip_prefix(k)).map(str::trim); let run = get("Exec=")?; let first = run.split_whitespace().next()?.trim_matches('"'); (Path::new(first).file_name()?.to_str()? == base || e.path().file_stem().is_some_and(|s| s.eq_ignore_ascii_case(base))).then(|| get("Icon=").map(String::from))? })?;
    let at = if name.starts_with('/') { vec![PathBuf::from(&name)] } else { roots.iter().flat_map(|r| ["48x48", "64x64", "32x32", "128x128", "256x256"].map(|s| r.join(format!("icons/hicolor/{s}/apps/{name}.png"))).into_iter().chain([r.join(format!("pixmaps/{name}.png"))])).collect() };
    let f = at.into_iter().find(|p| p.extension().is_some_and(|x| x == "png") && fs::metadata(p).is_ok_and(|m| m.len() < 2_000_000))?; let i = image::open(f).ok()?.thumbnail(64, 64).to_rgba8(); Some(ColorImage::from_rgba_unmultiplied([i.width() as usize, i.height() as usize], i.as_raw()))
}
#[cfg(not(any(windows, target_os = "linux")))] fn find(_: &str) -> Option<ColorImage> { None }
