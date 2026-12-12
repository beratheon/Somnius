//! Canonical Somnius Design System Tokens.
//!
//! Single source of truth for Somnius's editorial cinema design language,
//! exportable as JSON so macOS (SwiftUI), iOS (SwiftUI), Android (Jetpack Compose),
//! Windows (WinUI/Slint/Tauri), and Web (CSS/React) render the exact same luxury aesthetic.

pub const SOMNIUS_DESIGN_TOKENS_JSON: &str = r##"{
  "brand": "Somnius",
  "version": "2.0.0",
  "typography": {
    "display_serif": "Baskerville",
    "display_fallback": "Georgia, serif",
    "ui_sans": "SF Pro Text",
    "mono": "SF Mono"
  },
  "themes": {
    "oled": { "base": "#000000", "surface": "#141414", "card": "#0D0D0D", "ambient_intensity": 0.10 },
    "zinc": { "base": "#121214", "surface": "#1C1C21", "card": "#17171C", "ambient_intensity": 0.24 },
    "navy": { "base": "#0A0F1A", "surface": "#121A2B", "card": "#0F1724", "ambient_intensity": 0.28 }
  },
  "soft_tones": {
    "neutral": "#D1D1D1",
    "mist": "#A8BDD6",
    "sage": "#9EC2A8",
    "sand": "#D6C49E",
    "lavender": "#BDB3D6",
    "rose": "#D9A6B8"
  },
  "radii": {
    "card_sm": 10,
    "card_md": 16,
    "card_lg": 22,
    "hero": 24,
    "pill": 999
  },
  "motion": {
    "hover_ms": 180,
    "nav_spring_response": 0.32,
    "aura_transition_ms": 1050
  }
}"##;
