use std::path::Path;
use url::Url;

use crate::models::ItemKind;

#[derive(Debug, Clone)]
pub struct Classification {
    pub kind: ItemKind,
    pub title: String,
    pub subtitle: String,
    pub preview_lines: Vec<String>,
    pub badge: String,
    pub color_rgba: Option<u32>,
    pub file_path: Option<String>,
    pub byte_size: u64,
    pub is_sensitive: bool,
    pub char_count: u32,
    pub line_count: u32,
}

pub fn classify_text(raw: &str, source_bundle_id: &str) -> Classification {
    let trimmed = raw.trim();
    let char_count = raw.chars().count() as u32;
    let line_count = raw.lines().count().max(1) as u32;
    let byte_size = raw.len() as u64;

    let is_sensitive = detect_sensitive(trimmed);

    // 1. Check if text is a `file://` URL or an existing single-line absolute local file path
    if line_count == 1 {
        if let Some(file_cls) = try_classify_file_reference(trimmed) {
            return file_cls;
        }
    }

    // 2. Check if text is a CSS/HEX color value
    if line_count == 1 && char_count <= 48 {
        if let Some((rgba, hex_label, rgb_subtitle)) = parse_color(trimmed) {
            return Classification {
                kind: ItemKind::Color,
                title: trimmed.to_string(),
                subtitle: rgb_subtitle,
                preview_lines: vec![trimmed.to_string()],
                badge: hex_label,
                color_rgba: Some(rgba),
                file_path: None,
                byte_size,
                is_sensitive: false,
                char_count,
                line_count: 1,
            };
        }
    }

    // 3. Check if text is a single HTTP/HTTPS URL
    if line_count == 1 && !trimmed.contains(char::is_whitespace) {
        if trimmed.starts_with("https://") || trimmed.starts_with("http://") {
            if let Ok(parsed) = Url::parse(trimmed) {
                let host = parsed.host_str().unwrap_or("URL").to_string();
                return Classification {
                    kind: ItemKind::Link,
                    title: truncate_chars(trimmed, 120),
                    subtitle: format!("{} · {} chars", host, char_count),
                    preview_lines: vec![truncate_chars(trimmed, 160)],
                    badge: host,
                    color_rgba: None,
                    file_path: None,
                    byte_size,
                    is_sensitive,
                    char_count,
                    line_count: 1,
                };
            }
        }
    }

    // Build clean multi-line preview (up to 3 non-empty lines)
    let preview_lines = build_preview_lines(raw, is_sensitive);
    let title = preview_lines
        .first()
        .cloned()
        .unwrap_or_else(|| truncate_chars(trimmed, 100));

    // 4. Detect Code vs Text
    if let Some(lang) = detect_code_language(trimmed, source_bundle_id, line_count) {
        let subtitle = format!("{} · {} lines · {} chars", lang, line_count, char_count);
        return Classification {
            kind: ItemKind::Code,
            title,
            subtitle,
            preview_lines,
            badge: lang.to_string(),
            color_rgba: None,
            file_path: None,
            byte_size,
            is_sensitive,
            char_count,
            line_count,
        };
    }

    let badge = if is_sensitive {
        "Secret".to_string()
    } else if line_count > 1 {
        format!("{}L", line_count)
    } else {
        format!("{}c", char_count)
    };

    let subtitle = if line_count > 1 {
        format!("{} lines · {} chars", line_count, char_count)
    } else {
        format!("{} chars", char_count)
    };

    Classification {
        kind: ItemKind::Text,
        title,
        subtitle,
        preview_lines,
        badge,
        color_rgba: None,
        file_path: None,
        byte_size,
        is_sensitive,
        char_count,
        line_count,
    }
}

pub fn classify_files(paths: &[String]) -> Classification {
    let first = paths.first().map(|s| s.as_str()).unwrap_or("");
    let path_obj = Path::new(first);
    let file_name = path_obj
        .file_name()
        .and_then(|n| n.to_str())
        .unwrap_or(first)
        .to_string();

    let mut total_bytes = 0u64;
    for p in paths {
        if let Ok(meta) = std::fs::metadata(p) {
            total_bytes = total_bytes.saturating_add(meta.len());
        }
    }

    let media_badge = detect_file_badge(path_obj, paths.len());
    let title = if paths.len() == 1 {
        file_name.clone()
    } else {
        format!("{} (+{} files)", file_name, paths.len() - 1)
    };

    let parent_dir = path_obj
        .parent()
        .and_then(|p| p.to_str())
        .map(shorten_home_dir)
        .unwrap_or_default();

    let size_label = if total_bytes > 0 {
        format_bytes(total_bytes)
    } else {
        "Path".to_string()
    };

    let subtitle = if parent_dir.is_empty() {
        size_label
    } else {
        format!("{} · {}", size_label, parent_dir)
    };

    let preview_lines: Vec<String> = paths
        .iter()
        .take(3)
        .map(|p| shorten_home_dir(p))
        .collect();

    Classification {
        kind: ItemKind::File,
        title,
        subtitle,
        preview_lines,
        badge: media_badge,
        color_rgba: None,
        file_path: Some(first.to_string()),
        byte_size: total_bytes,
        is_sensitive: false,
        char_count: first.chars().count() as u32,
        line_count: paths.len() as u32,
    }
}

fn try_classify_file_reference(trimmed: &str) -> Option<Classification> {
    if trimmed.starts_with("file://") {
        // Handle both percent-encoded `file:///Users/.../%E6%88%AA%E5%B1%8F.png`
        // and unencoded `file:///Users/evan/Downloads/截屏 2026-12-21 18.06.18.png`
        let decoded_path = if let Ok(url) = Url::parse(trimmed) {
            url.to_file_path()
                .ok()
                .and_then(|p| p.to_str().map(|s| s.to_string()))
                .unwrap_or_else(|| percent_decode_str(trimmed.trim_start_matches("file://")))
        } else {
            let stripped = trimmed
                .strip_prefix("file://localhost")
                .or_else(|| trimmed.strip_prefix("file://"))?;
            percent_decode_str(stripped)
        };

        if decoded_path.starts_with('/') {
            return Some(classify_files(&[decoded_path]));
        }
    }

    // Also upgrade bare absolute paths to media/files if they actually exist on disk
    if (trimmed.starts_with("/Users/") || trimmed.starts_with("/Volumes/") || trimmed.starts_with("/tmp/"))
        && trimmed.len() < 512
    {
        let p = Path::new(trimmed);
        if p.exists() && p.file_name().is_some() {
            // Upgrade if it has a file extension or is an existing file
            if p.is_file() || p.extension().is_some() {
                return Some(classify_files(&[trimmed.to_string()]));
            }
        }
    }

    None
}

fn detect_file_badge(path: &Path, count: usize) -> String {
    if count > 1 {
        return format!("{} Files", count);
    }
    if path.is_dir() {
        return "Folder".to_string();
    }
    let ext = path
        .extension()
        .and_then(|e| e.to_str())
        .unwrap_or("")
        .to_ascii_lowercase();
    match ext.as_str() {
        "png" | "jpg" | "jpeg" | "webp" | "gif" | "heic" | "tiff" | "svg" | "bmp" => {
            format!("IMG · {}", ext.to_ascii_uppercase())
        }
        "mp4" | "mov" | "mkv" | "webm" | "avi" | "m4v" => {
            format!("VID · {}", ext.to_ascii_uppercase())
        }
        "mp3" | "wav" | "flac" | "m4a" | "aac" | "ogg" => {
            format!("AUD · {}", ext.to_ascii_uppercase())
        }
        "pdf" => "PDF".to_string(),
        "zip" | "tar" | "gz" | "7z" | "rar" | "dmg" | "pkg" => ext.to_ascii_uppercase(),
        "" => "File".to_string(),
        other => other.to_ascii_uppercase(),
    }
}

pub fn shorten_home_dir(path: &str) -> String {
    if let Ok(home) = std::env::var("HOME") {
        if !home.is_empty() && path.starts_with(&home) {
            return format!("~{}", &path[home.len()..]);
        }
    }
    path.to_string()
}

pub fn format_bytes(bytes: u64) -> String {
    const KB: f64 = 1024.0;
    const MB: f64 = KB * 1024.0;
    const GB: f64 = MB * 1024.0;
    let b = bytes as f64;
    if b >= GB {
        format!("{:.2} GB", b / GB)
    } else if b >= MB {
        format!("{:.1} MB", b / MB)
    } else if b >= KB {
        format!("{:.1} KB", b / KB)
    } else {
        format!("{} B", bytes)
    }
}

fn percent_decode_str(input: &str) -> String {
    let bytes = input.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == b'%' && i + 2 < bytes.len() {
            if let (Some(h), Some(l)) = (hex_val(bytes[i + 1]), hex_val(bytes[i + 2])) {
                out.push((h << 4) | l);
                i += 3;
                continue;
            }
        }
        out.push(bytes[i]);
        i += 1;
    }
    String::from_utf8_lossy(&out).into_owned()
}

fn hex_val(b: u8) -> Option<u8> {
    match b {
        b'0'..=b'9' => Some(b - b'0'),
        b'a'..=b'f' => Some(b - b'a' + 10),
        b'A'..=b'F' => Some(b - b'A' + 10),
        _ => None,
    }
}

pub fn build_preview_lines(raw: &str, is_sensitive: bool) -> Vec<String> {
    if is_sensitive {
        return vec![mask_secret(raw.trim())];
    }
    let mut lines = Vec::with_capacity(3);
    for line in raw.lines() {
        let cleaned = line.trim();
        if cleaned.is_empty() {
            continue;
        }
        // Collapse excessive internal tabs/spaces for clean dense display
        let normalized = collapse_whitespace(cleaned, 140);
        lines.push(normalized);
        if lines.len() == 3 {
            break;
        }
    }
    if lines.is_empty() {
        lines.push("(Whitespace)".to_string());
    }
    lines
}

fn collapse_whitespace(s: &str, max_chars: usize) -> String {
    let mut out = String::with_capacity(s.len().min(max_chars + 4));
    let mut prev_space = false;
    let mut count = 0usize;
    for ch in s.chars() {
        if ch.is_whitespace() {
            if !prev_space {
                out.push(' ');
                prev_space = true;
                count += 1;
            }
        } else {
            out.push(ch);
            prev_space = false;
            count += 1;
        }
        if count >= max_chars {
            out.push('…');
            break;
        }
    }
    out
}

pub fn truncate_chars(s: &str, max_chars: usize) -> String {
    let mut out = String::new();
    for (idx, ch) in s.chars().enumerate() {
        if idx >= max_chars {
            out.push('…');
            break;
        }
        out.push(ch);
    }
    out
}

pub fn detect_sensitive(trimmed: &str) -> bool {
    if trimmed.len() < 16 || trimmed.len() > 8192 {
        return false;
    }
    if trimmed.contains("-----BEGIN ") && trimmed.contains("PRIVATE KEY-----") {
        return true;
    }
    // Single-token secret prefixes
    if !trimmed.contains(char::is_whitespace) {
        let prefixes = [
            "sk-proj-",
            "sk-ant-",
            "sk-live-",
            "ghp_",
            "gho_",
            "ghs_",
            "github_pat_",
            "xoxb-",
            "xoxp-",
            "AIzaSy",
            "glpat-",
        ];
        if prefixes.iter().any(|p| trimmed.starts_with(p)) && trimmed.len() >= 24 {
            return true;
        }
        if trimmed.starts_with("sk-")
            && trimmed.len() >= 32
            && trimmed.chars().skip(3).all(|c| c.is_ascii_alphanumeric() || c == '-' || c == '_')
        {
            return true;
        }
        if trimmed.starts_with("AKIA")
            && trimmed.len() == 20
            && trimmed.chars().all(|c| c.is_ascii_uppercase() || c.is_ascii_digit())
        {
            return true;
        }
        // JWT detection: eyJ... . eyJ... . signature
        let parts: Vec<&str> = trimmed.split('.').collect();
        if parts.len() == 3
            && parts[0].starts_with("eyJ")
            && parts[1].starts_with("eyJ")
            && parts[2].len() >= 16
        {
            return true;
        }
    }
    false
}

pub fn mask_secret(s: &str) -> String {
    let chars: Vec<char> = s.chars().collect();
    if chars.len() <= 12 {
        return "••••••••••••".to_string();
    }
    let head: String = chars[..7].iter().collect();
    let tail: String = chars[chars.len() - 4..].iter().collect();
    format!("{}••••••••{}", head, tail)
}

fn detect_code_language(
    trimmed: &str,
    _source_bundle_id: &str,
    line_count: u32,
) -> Option<&'static str> {
    if trimmed.len() < 8 {
        return None;
    }

    // JSON object / array check
    if ((trimmed.starts_with('{') && trimmed.ends_with('}'))
        || (trimmed.starts_with('[') && trimmed.ends_with(']')))
        && trimmed.contains(':')
        && serde_json::from_str::<serde_json::Value>(trimmed).is_ok()
    {
        return Some("JSON");
    }

    // SQL check
    let upper_prefix: String = trimmed.chars().take(24).collect::<String>().to_ascii_uppercase();
    if ["SELECT ", "INSERT INTO ", "UPDATE ", "CREATE TABLE ", "ALTER TABLE ", "WITH "]
        .iter()
        .any(|kw| upper_prefix.starts_with(kw))
        && (trimmed.contains("FROM") || trimmed.contains("from") || trimmed.contains(';'))
    {
        return Some("SQL");
    }

    // Shell command check
    if trimmed.starts_with("#!/bin/")
        || trimmed.starts_with("#!/usr/bin/env ")
        || trimmed.starts_with("brew install ")
        || trimmed.starts_with("cargo ")
        || trimmed.starts_with("git ")
        || trimmed.starts_with("curl ")
        || trimmed.starts_with("docker ")
        || trimmed.starts_with("kubectl ")
    {
        return Some("Shell");
    }

    if line_count >= 2 {
        if trimmed.contains("fn ") && (trimmed.contains("let ") || trimmed.contains("pub ") || trimmed.contains("->")) {
            return Some("Rust");
        }
        if (trimmed.contains("import SwiftUI") || trimmed.contains("import AppKit") || trimmed.contains("func "))
            && (trimmed.contains("let ") || trimmed.contains("var ") || trimmed.contains("guard "))
        {
            return Some("Swift");
        }
        if (trimmed.contains("const ") || trimmed.contains("export ") || trimmed.contains("interface "))
            && (trimmed.contains("=>") || trimmed.contains("from '") || trimmed.contains("from \"") || trimmed.contains(": "))
        {
            return Some("TS/JS");
        }
        if (trimmed.contains("def ") || trimmed.contains("async def "))
            && (trimmed.contains("import ") || trimmed.contains("return ") || trimmed.contains("self."))
        {
            return Some("Python");
        }
        if trimmed.starts_with("<!DOCTYPE html") || (trimmed.starts_with('<') && trimmed.contains("</")) {
            return Some("HTML");
        }
    }

    None
}

pub fn parse_color(s: &str) -> Option<(u32, String, String)> {
    let trimmed = s.trim();
    if let Some(hex) = trimmed.strip_prefix('#') {
        let (r, g, b, a) = match hex.len() {
            3 => {
                let r = u8::from_str_radix(&hex[0..1], 16).ok()? * 17;
                let g = u8::from_str_radix(&hex[1..2], 16).ok()? * 17;
                let b = u8::from_str_radix(&hex[2..3], 16).ok()? * 17;
                (r, g, b, 255u8)
            }
            4 => {
                let r = u8::from_str_radix(&hex[0..1], 16).ok()? * 17;
                let g = u8::from_str_radix(&hex[1..2], 16).ok()? * 17;
                let b = u8::from_str_radix(&hex[2..3], 16).ok()? * 17;
                let a = u8::from_str_radix(&hex[3..4], 16).ok()? * 17;
                (r, g, b, a)
            }
            6 => {
                let r = u8::from_str_radix(&hex[0..2], 16).ok()?;
                let g = u8::from_str_radix(&hex[2..4], 16).ok()?;
                let b = u8::from_str_radix(&hex[4..6], 16).ok()?;
                (r, g, b, 255u8)
            }
            8 => {
                let r = u8::from_str_radix(&hex[0..2], 16).ok()?;
                let g = u8::from_str_radix(&hex[2..4], 16).ok()?;
                let b = u8::from_str_radix(&hex[4..6], 16).ok()?;
                let a = u8::from_str_radix(&hex[6..8], 16).ok()?;
                (r, g, b, a)
            }
            _ => return None,
        };
        let rgba = ((r as u32) << 24) | ((g as u32) << 16) | ((b as u32) << 8) | (a as u32);
        let hex_label = format!("#{:02X}{:02X}{:02X}", r, g, b);
        let sub = if a == 255 {
            format!("rgb({}, {}, {})", r, g, b)
        } else {
            format!("rgba({}, {}, {}, {:.2})", r, g, b, a as f32 / 255.0)
        };
        return Some((rgba, hex_label, sub));
    }

    let lower = trimmed.to_ascii_lowercase();
    if (lower.starts_with("rgb(") || lower.starts_with("rgba(")) && lower.ends_with(')') {
        let start = lower.find('(')? + 1;
        let inner = &lower[start..lower.len() - 1];
        let parts: Vec<&str> = inner.split(',').map(|p| p.trim()).collect();
        if parts.len() == 3 || parts.len() == 4 {
            let r: u8 = parts[0].parse().ok()?;
            let g: u8 = parts[1].parse().ok()?;
            let b: u8 = parts[2].parse().ok()?;
            let a: u8 = if parts.len() == 4 {
                let af: f32 = parts[3].parse().ok()?;
                if af <= 1.0 {
                    (af.clamp(0.0, 1.0) * 255.0).round() as u8
                } else {
                    (af.clamp(0.0, 255.0)).round() as u8
                }
            } else {
                255
            };
            let rgba = ((r as u32) << 24) | ((g as u32) << 16) | ((b as u32) << 8) | (a as u32);
            let hex_label = format!("#{:02X}{:02X}{:02X}", r, g, b);
            let sub = format!("{} · rgb({}, {}, {})", hex_label, r, g, b);
            return Some((rgba, hex_label, sub));
        }
    }

    None
}
