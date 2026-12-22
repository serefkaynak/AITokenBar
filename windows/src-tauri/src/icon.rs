//! The tray icon. Windows cannot show text next to a tray icon, so the percentage goes into the
//! drawing: a ring with the number in the middle. One icon alternates between the two limits:
//! the 5-hour limit (violet → pink ring, plain number) and the weekly limit (cyan → blue ring, blue number).
use std::sync::OnceLock;
use tiny_skia::{Color, LineCap, Paint, PathBuilder, Pixmap, Stroke, Transform};

type Rgb = (f32, f32, f32);

/// The colours of the Mac app's rings.
const CYAN: Rgb = (0.13, 0.86, 0.95);
const BLUE: Rgb = (0.25, 0.50, 1.00);
const VIOLET: Rgb = (0.58, 0.36, 0.98);
const PINK: Rgb = (0.98, 0.30, 0.62);
const AMBER: Rgb = (1.0, 0.62, 0.04);
const RED: Rgb = (1.0, 0.27, 0.23);

/// Which limit the icon is showing.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Limit {
    FiveHour,
    Week,
}

impl Limit {
    fn ends(self) -> (Rgb, Rgb) {
        match self {
            Limit::FiveHour => (VIOLET, PINK),
            Limit::Week => (CYAN, BLUE),
        }
    }

    /// The number's colour: the taskbar's text colour for the 5-hour limit, blue for the weekly one.
    fn ink(self, light: bool) -> Rgb {
        match (self, light) {
            (Limit::FiveHour, false) => (1.0, 1.0, 1.0),
            (Limit::FiveHour, true) => (0.09, 0.09, 0.11),
            (Limit::Week, false) => (0.30, 0.72, 1.0),
            (Limit::Week, true) => (0.05, 0.38, 0.85),
        }
    }
}

fn gradient(ends: (Rgb, Rgb), t: f64) -> Rgb {
    let f = t.clamp(0.0, 1.0) as f32;
    let (a, b) = ends;
    (a.0 + (b.0 - a.0) * f, a.1 + (b.1 - a.1) * f, a.2 + (b.2 - a.2) * f)
}

/// Warning level of a limit: 0, 80, 95 or 100.
pub fn level(fraction: Option<f64>) -> u8 {
    match fraction {
        Some(f) if f >= 0.995 => 100,
        Some(f) if f >= 0.95 => 95,
        Some(f) if f >= 0.80 => 80,
        _ => 0,
    }
}

/// "42" for 0.42; None when there is no data.
pub fn percent_text(fraction: Option<f64>) -> Option<String> {
    fraction.map(|f| format!("{}", (f * 100.0).round().clamp(0.0, 999.0) as u32))
}

fn font() -> Option<&'static fontdue::Font> {
    static FONT: OnceLock<Option<fontdue::Font>> = OnceLock::new();
    FONT.get_or_init(|| {
        let mut candidates: Vec<std::path::PathBuf> = Vec::new();
        if cfg!(windows) {
            let fonts = std::path::PathBuf::from(std::env::var("WINDIR").unwrap_or_else(|_| r"C:\Windows".into())).join("Fonts");
            for name in ["segoeuib.ttf", "arialbd.ttf", "tahomabd.ttf", "arial.ttf"] {
                candidates.push(fonts.join(name));
            }
        } else {
            candidates.push("/System/Library/Fonts/Supplemental/Arial Bold.ttf".into());
            candidates.push("/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf".into());
        }
        candidates.into_iter().find_map(|path| {
            let bytes = std::fs::read(path).ok()?;
            fontdue::Font::from_bytes(bytes, fontdue::FontSettings::default()).ok()
        })
    })
    .as_ref()
}

/// Is the taskbar light? Decides whether the number is drawn dark or white.
pub fn light_taskbar() -> bool {
    #[cfg(windows)]
    {
        use winreg::enums::HKEY_CURRENT_USER;
        winreg::RegKey::predef(HKEY_CURRENT_USER)
            .open_subkey(r"Software\Microsoft\Windows\CurrentVersion\Themes\Personalize")
            .and_then(|key| key.get_value::<u32, _>("SystemUsesLightTheme"))
            .map(|v| v == 1)
            .unwrap_or(false)
    }
    #[cfg(not(windows))]
    {
        false
    }
}

/// One state of the icon. At rest `arc` and `number` are the limit's value; during an animation
/// they move separately and the number can fade.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Frame {
    pub limit: Limit,
    /// How much of the ring is filled, 0…1. None while there is no data: only the faint track is drawn.
    pub arc: Option<f64>,
    /// The value written in the middle.
    pub number: Option<f64>,
    /// Opacity of the number, 0…1.
    pub alpha: f32,
}

/// The dot on the icon's corner.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Badge {
    /// A source that was working stopped working.
    Error,
    /// A service incident is reported.
    Incident,
    /// An update is available.
    Update,
}

/// Puts a dot on the top right corner of a drawn icon (straight RGBA, `size` × `size`),
/// with a clear rim so it stands apart from the ring.
pub fn stamp_badge(rgba: &mut [u8], size: u32, badge: Badge) {
    let color: Rgb = match badge {
        Badge::Error => RED,
        Badge::Incident => AMBER,
        Badge::Update => BLUE,
    };
    let s = size as f32;
    let radius = (s * 0.19).max(2.5);
    let rim = (s * 0.06).max(1.0);
    let (cx, cy) = (s - radius, radius);
    for y in 0..size {
        for x in 0..size {
            let d = ((x as f32 + 0.5 - cx).powi(2) + (y as f32 + 0.5 - cy).powi(2)).sqrt();
            let i = ((y * size + x) * 4) as usize;
            // Clear what lies under the dot and its rim.
            let clear = (radius + rim - d + 0.5).clamp(0.0, 1.0);
            let under = rgba[i + 3] as f32 / 255.0 * (1.0 - clear);
            let a = (radius - d + 0.5).clamp(0.0, 1.0);
            let out = a + under * (1.0 - a);
            if out <= 0.0 {
                rgba[i..i + 4].copy_from_slice(&[0, 0, 0, 0]);
                continue;
            }
            for (k, c) in [color.0, color.1, color.2].into_iter().enumerate() {
                rgba[i + k] = ((c * 255.0 * a + rgba[i + k] as f32 * under * (1.0 - a)) / out).round() as u8;
            }
            rgba[i + 3] = (out * 255.0).round() as u8;
        }
    }
}

/// Draws the icon for one limit at rest.
#[cfg(test)]
pub fn render(fraction: Option<f64>, limit: Limit, size: u32, light: bool) -> Vec<u8> {
    render_frame(&Frame { limit, arc: fraction, number: fraction, alpha: 1.0 }, size, light, true)
}

/// Draws one frame and returns straight (not premultiplied) RGBA, `size` × `size`.
/// `light`: the taskbar is light. `colorful` off: ring and number take the taskbar's text colour.
pub fn render_frame(frame: &Frame, size: u32, light: bool, colorful: bool) -> Vec<u8> {
    let (limit, fraction) = (frame.limit, frame.number.or(frame.arc));
    let s = size as f32;
    let mut pixmap = Pixmap::new(size, size).expect("icon size");
    let ink = if light { (0.09, 0.09, 0.11) } else { (1.0, 1.0, 1.0) };
    let line = (s * 0.1).max(1.5);
    let radius = s / 2.0 - line / 2.0 - s * 0.015;
    let center = s / 2.0;
    let point = |turn: f64| {
        let a = turn * std::f64::consts::TAU;
        (center + radius * a.sin() as f32, center - radius * a.cos() as f32)
    };
    let stroke = Stroke { width: line, line_cap: LineCap::Round, ..Stroke::default() };
    let mut paint = Paint::default();
    paint.anti_alias = true;

    // Faint track.
    if let Some(track) = PathBuilder::from_circle(center, center, radius) {
        paint.set_color(Color::from_rgba(ink.0, ink.1, ink.2, 0.28).unwrap());
        pixmap.stroke_path(&track, &paint, &Stroke { width: line, ..Stroke::default() }, Transform::identity(), None);
    }

    // Amber from 80%, red from 95%: ring and number alike.
    let tint = match level(fraction) {
        0 => None,
        80 => Some(AMBER),
        _ => Some(RED),
    };

    // The arc, clockwise from 12 o'clock.
    let p = frame.arc.unwrap_or(0.0).clamp(0.0, 1.0);
    if p > 0.0 {
        let segments = ((48.0 * p).round() as usize).max(4);
        for i in 0..segments {
            let (t0, t1) = (i as f64 / segments as f64, (i + 1) as f64 / segments as f64);
            let mut path = PathBuilder::new();
            let (x0, y0) = point(p * t0);
            path.move_to(x0, y0);
            for k in 1..=4 {
                let (x, y) = point(p * (t0 + (t1 - t0) * k as f64 / 4.0));
                path.line_to(x, y);
            }
            let Some(path) = path.finish() else { continue };
            let c = tint.unwrap_or_else(|| if colorful { gradient(limit.ends(), t0) } else { ink });
            paint.set_color(Color::from_rgba(c.0, c.1, c.2, 1.0).unwrap());
            pixmap.stroke_path(&path, &paint, &stroke, Transform::identity(), None);
        }
    }

    let mut rgba: Vec<u8> = Vec::with_capacity((size * size * 4) as usize);
    for px in pixmap.pixels() {
        let c = px.demultiply();
        rgba.extend_from_slice(&[c.red(), c.green(), c.blue(), c.alpha()]);
    }

    // The percentage in the middle.
    if let (Some(text), Some(font), true) = (percent_text(frame.number), font(), frame.alpha > 0.0) {
        let color = tint.unwrap_or_else(|| if colorful { limit.ink(light) } else { ink });
        let inner = s - 2.0 * line - (s * 0.06).max(1.0);
        draw_text(&mut rgba, size, &text, font, inner, color, frame.alpha.min(1.0));
    }
    rgba
}

/// Draws `text` centred, as large as fits a circle of diameter `inner`.
fn draw_text(rgba: &mut [u8], size: u32, text: &str, font: &fontdue::Font, inner: f32, color: (f32, f32, f32), alpha: f32) {
    let measure = |px: f32| -> (f32, f32) {
        let width: f32 = text.chars().map(|c| font.metrics(c, px).advance_width).sum();
        (width, font.metrics('0', px).height as f32)
    };
    let mut px = size as f32 * 0.62;
    for _ in 0..4 {
        let (w, h) = measure(px);
        let diagonal = (w * w + h * h).sqrt();
        if diagonal <= inner {
            break;
        }
        px *= inner / diagonal;
    }
    let (width, height) = measure(px);
    let mut pen = (size as f32 - width) / 2.0;
    let baseline = ((size as f32 + height) / 2.0).round();
    let ink = [(color.0 * 255.0) as u8, (color.1 * 255.0) as u8, (color.2 * 255.0) as u8];
    for ch in text.chars() {
        let (m, bitmap) = font.rasterize(ch, px);
        let left = (pen + m.xmin as f32).round() as i32;
        let top = baseline as i32 - m.height as i32 - m.ymin;
        for row in 0..m.height {
            for col in 0..m.width {
                let (x, y) = (left + col as i32, top + row as i32);
                if x < 0 || y < 0 || x >= size as i32 || y >= size as i32 {
                    continue;
                }
                let a = bitmap[row * m.width + col] as f32 / 255.0 * alpha;
                if a <= 0.0 {
                    continue;
                }
                let i = ((y as u32 * size + x as u32) * 4) as usize;
                let under = rgba[i + 3] as f32 / 255.0;
                let out = a + under * (1.0 - a);
                for k in 0..3 {
                    let mixed = (ink[k] as f32 * a + rgba[i + k] as f32 * under * (1.0 - a)) / out;
                    rgba[i + k] = mixed.round() as u8;
                }
                rgba[i + 3] = (out * 255.0).round() as u8;
            }
        }
        pen += m.advance_width;
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn levels_follow_the_mac_thresholds() {
        assert_eq!(level(None), 0);
        assert_eq!(level(Some(0.79)), 0);
        assert_eq!(level(Some(0.80)), 80);
        assert_eq!(level(Some(0.95)), 95);
        assert_eq!(level(Some(0.994)), 95);
        assert_eq!(level(Some(1.3)), 100);
    }

    #[test]
    fn percent_text_rounds() {
        assert_eq!(percent_text(Some(0.424)).as_deref(), Some("42"));
        assert_eq!(percent_text(Some(1.0)).as_deref(), Some("100"));
        assert_eq!(percent_text(None), None);
    }

    #[test]
    fn the_badge_sits_in_the_top_right_corner() {
        let size = 32;
        let mut rgba = render(Some(0.42), Limit::FiveHour, size, false);
        let before = rgba.clone();
        stamp_badge(&mut rgba, size, Badge::Error);
        let pixel = |data: &[u8], x: u32, y: u32| data[((y * size + x) * 4) as usize..][..4].to_vec();
        // The dot's centre is opaque red; the bottom left corner is untouched.
        assert_eq!(pixel(&rgba, 26, 6), vec![255, 69, 59, 255]);
        assert_eq!(pixel(&rgba, 4, 28), pixel(&before, 4, 28));
    }

    #[test]
    fn renders_the_requested_size() {
        let rgba = render(Some(0.42), Limit::FiveHour, 32, false);
        assert_eq!(rgba.len(), 32 * 32 * 4);
        // The arc starts at 12 o'clock: the top middle is opaque, the corner is empty.
        assert!(rgba[(1 * 32 + 16) * 4 + 3] > 200);
        assert_eq!(rgba[3], 0);
    }

    /// Writes a contact sheet of sample icons when AITOKENBAR_ICON_DIR is set (for eyeballing).
    #[test]
    fn dumps_samples_when_asked() {
        let Ok(dir) = std::env::var("AITOKENBAR_ICON_DIR") else { return };
        let samples = [
            (Some(0.42), Limit::FiveHour, false),
            (Some(0.63), Limit::Week, false),
            (Some(0.86), Limit::Week, false),
            (Some(1.0), Limit::FiveHour, false),
            (Some(0.42), Limit::FiveHour, true),
            (Some(0.63), Limit::Week, true),
            (None, Limit::FiveHour, false),
        ];
        let mut sheet = Pixmap::new(150 * samples.len() as u32, 400).unwrap();
        for (i, (fraction, limit, light)) in samples.into_iter().enumerate() {
            let bg = if light { [243u8, 243, 243] } else { [32u8, 32, 36] };
            let x0 = i as u32 * 150;
            let w = sheet.width();
            for y in 0..400 {
                for x in x0..x0 + 150 {
                    sheet.pixels_mut()[(y * w + x) as usize] = tiny_skia::PremultipliedColorU8::from_rgba(bg[0], bg[1], bg[2], 255).unwrap();
                }
            }
            let mut y0 = 10u32;
            for (size, zoom) in [(16u32, 1u32), (16, 6), (32, 1), (32, 4), (64, 1)] {
                let rgba = render(fraction, limit, size, light);
                for y in 0..size * zoom {
                    for x in 0..size * zoom {
                        let j = (((y / zoom) * size + x / zoom) * 4) as usize;
                        let a = rgba[j + 3] as f32 / 255.0;
                        let mix = |k: usize| (rgba[j + k] as f32 * a + bg[k] as f32 * (1.0 - a)).round() as u8;
                        sheet.pixels_mut()[((y0 + y) * w + x0 + 10 + x) as usize] =
                            tiny_skia::PremultipliedColorU8::from_rgba(mix(0), mix(1), mix(2), 255).unwrap();
                    }
                }
                y0 += size * zoom + 8;
            }
        }
        sheet.save_png(format!("{dir}/sheet.png")).unwrap();
    }
}
