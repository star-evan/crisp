use std::collections::HashSet;
use std::fs;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::{Instant, SystemTime, UNIX_EPOCH};

use nucleo_matcher::pattern::{CaseMatching, Normalization, Pattern};
use nucleo_matcher::{Config, Matcher, Utf32String};
use parking_lot::{Mutex, RwLock};
use rusqlite::{params, Connection, OptionalExtension};
use thiserror::Error;

use crate::classifier::{classify_files, classify_text, format_bytes, truncate_chars};
use crate::models::{
    ClipboardDetail, ClipboardSummary, EngineStats, FilterTab, ImportReport, IngestResult,
    ItemKind, SearchResponse,
};

#[derive(Debug, Error)]
pub enum CrispError {
    #[error("SQLite error: {0}")]
    Sqlite(#[from] rusqlite::Error),
    #[error("I/O error: {0}")]
    Io(#[from] std::io::Error),
    #[error("JSON error: {0}")]
    Json(#[from] serde_json::Error),
    #[error("Invalid input: {0}")]
    InvalidInput(String),
}

pub type Result<T> = std::result::Result<T, CrispError>;

const DEFAULT_MAX_ITEMS: usize = 5_000;
const HAYSTACK_CHAR_CAP: usize = 420;

#[derive(Clone)]
struct HotEntry {
    summary: ClipboardSummary,
    content_hash: String,
    dhash: u64,
    char_mask: u64,
    ocr_text: String,
    haystack: Utf32String,
}

impl HotEntry {
    fn rebuild_haystack(&mut self, body_excerpt: &str) {
        let mut buf = String::with_capacity(256);
        buf.push_str(&self.summary.title);
        buf.push(' ');
        for line in &self.summary.preview_lines {
            buf.push_str(line);
            buf.push(' ');
        }
        if !body_excerpt.is_empty() {
            buf.push_str(body_excerpt);
            buf.push(' ');
        }
        if !self.ocr_text.is_empty() {
            buf.push_str(&self.ocr_text);
            buf.push(' ');
        }
        if !self.summary.source_app.is_empty() {
            buf.push_str(&self.summary.source_app);
            buf.push(' ');
        }
        buf.push_str(&self.summary.badge);

        let capped = truncate_chars(&buf, HAYSTACK_CHAR_CAP);
        self.char_mask = compute_char_bloom_mask(&capped);
        self.haystack = Utf32String::from(capped.as_str());
    }
}

/// 64-bit case-insensitive character + Unicode bloom filter mask.
/// Bits 0..26: ASCII a-z
/// Bits 26..36: ASCII 0-9
/// Bits 36..64: 28-bit FNV mix for symbols and CJK/Unicode codepoints
#[inline]
fn compute_char_bloom_mask(s: &str) -> u64 {
    let mut mask = 0u64;
    for ch in s.chars() {
        if let Some(bit) = char_bloom_bit(ch) {
            mask |= 1u64 << bit;
        }
    }
    mask
}

#[inline]
fn char_bloom_bit(ch: char) -> Option<u32> {
    if ch.is_whitespace() {
        return None;
    }
    if ch.is_ascii() {
        let b = ch.to_ascii_lowercase() as u8;
        match b {
            b'a'..=b'z' => Some((b - b'a') as u32),
            b'0'..=b'9' => Some(26 + (b - b'0') as u32),
            _ => Some(36 + ((b as u32).wrapping_mul(2654435761) % 28)),
        }
    } else {
        let code = (ch as u32).wrapping_mul(2654435761);
        Some(36 + ((code >> 12) % 28))
    }
}

pub struct CrispEngine {
    data_dir: PathBuf,
    cas_dir: PathBuf,
    thumbs_dir: PathBuf,
    db_path: PathBuf,
    conn: Mutex<Connection>,
    hot_index: RwLock<Vec<HotEntry>>,
    max_items: AtomicU64,
    last_search_micros: AtomicU64,
}

impl CrispEngine {
    pub fn open<P: AsRef<Path>>(data_dir: P) -> Result<Self> {
        let data_dir = data_dir.as_ref().to_path_buf();
        let cas_dir = data_dir.join("cas");
        let thumbs_dir = data_dir.join("thumbs");
        fs::create_dir_all(&cas_dir)?;
        fs::create_dir_all(&thumbs_dir)?;

        let db_path = data_dir.join("crisp.sqlite3");
        let conn = Connection::open(&db_path)?;
        conn.execute_batch(
            "
            PRAGMA journal_mode = WAL;
            PRAGMA synchronous = NORMAL;
            PRAGMA temp_store = MEMORY;
            PRAGMA mmap_size = 268435456;
            PRAGMA cache_size = -16000;
            PRAGMA foreign_keys = ON;

            CREATE TABLE IF NOT EXISTS items (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                content_hash TEXT NOT NULL UNIQUE,
                kind TEXT NOT NULL,
                title TEXT NOT NULL,
                subtitle TEXT NOT NULL,
                preview_json TEXT NOT NULL,
                full_text TEXT NOT NULL DEFAULT '',
                ocr_text TEXT NOT NULL DEFAULT '',
                badge TEXT NOT NULL DEFAULT '',
                source_app TEXT NOT NULL DEFAULT '',
                source_bundle_id TEXT NOT NULL DEFAULT '',
                byte_size INTEGER NOT NULL DEFAULT 0,
                width INTEGER NOT NULL DEFAULT 0,
                height INTEGER NOT NULL DEFAULT 0,
                dhash INTEGER NOT NULL DEFAULT 0,
                color_rgba INTEGER,
                thumb_rel TEXT,
                image_rel TEXT,
                file_path TEXT,
                extra_files_json TEXT NOT NULL DEFAULT '[]',
                is_pinned INTEGER NOT NULL DEFAULT 0,
                is_sensitive INTEGER NOT NULL DEFAULT 0,
                copy_count INTEGER NOT NULL DEFAULT 1,
                char_count INTEGER NOT NULL DEFAULT 0,
                line_count INTEGER NOT NULL DEFAULT 1,
                first_copied_ms INTEGER NOT NULL,
                last_copied_ms INTEGER NOT NULL
            );

            CREATE INDEX IF NOT EXISTS idx_items_order
                ON items(is_pinned DESC, last_copied_ms DESC);
            CREATE INDEX IF NOT EXISTS idx_items_kind
                ON items(kind, last_copied_ms DESC);
            ",
        )?;

        let engine = Self {
            data_dir,
            cas_dir,
            thumbs_dir,
            db_path,
            conn: Mutex::new(conn),
            hot_index: RwLock::new(Vec::new()),
            max_items: AtomicU64::new(DEFAULT_MAX_ITEMS as u64),
            last_search_micros: AtomicU64::new(0),
        };
        engine.reload_hot_index()?;
        Ok(engine)
    }

    pub fn set_max_items(&self, max_items: usize) {
        self.max_items
            .store(max_items.max(50) as u64, Ordering::Relaxed);
    }

    fn reload_hot_index(&self) -> Result<()> {
        let conn = self.conn.lock();
        let mut stmt = conn.prepare(
            "SELECT
                id, content_hash, kind, title, subtitle, preview_json,
                substr(full_text, 1, 300), ocr_text, badge, source_app, source_bundle_id,
                byte_size, width, height, dhash, color_rgba, thumb_rel, image_rel, file_path,
                is_pinned, is_sensitive, copy_count, char_count, line_count, last_copied_ms
             FROM items
             ORDER BY is_pinned DESC, last_copied_ms DESC",
        )?;

        let rows = stmt.query_map([], |row| {
            let preview_json: String = row.get(5)?;
            let preview_lines: Vec<String> =
                serde_json::from_str(&preview_json).unwrap_or_default();
            let body_excerpt: String = row.get(6)?;
            let ocr_text: String = row.get(7)?;
            let dhash_i64: i64 = row.get(14)?;
            let color_opt: Option<i64> = row.get(15)?;
            let thumb_rel: Option<String> = row.get(16)?;
            let image_rel: Option<String> = row.get(17)?;

            let summary = ClipboardSummary {
                id: row.get(0)?,
                kind: ItemKind::from_str(&row.get::<_, String>(2)?),
                title: row.get(3)?,
                subtitle: row.get(4)?,
                preview_lines,
                badge: row.get(8)?,
                source_app: row.get(9)?,
                source_bundle_id: row.get(10)?,
                byte_size: row.get::<_, i64>(11)? as u64,
                width: row.get::<_, i64>(12)? as u32,
                height: row.get::<_, i64>(13)? as u32,
                color_rgba: color_opt.map(|v| v as u32),
                thumb_path: thumb_rel.map(|r| self.resolve_rel_path(&r)),
                image_path: image_rel.map(|r| self.resolve_rel_path(&r)),
                file_path: row.get(18)?,
                ocr_snippet: None,
                is_pinned: row.get::<_, i64>(19)? != 0,
                is_sensitive: row.get::<_, i64>(20)? != 0,
                copy_count: row.get::<_, i64>(21)? as u32,
                char_count: row.get::<_, i64>(22)? as u32,
                line_count: row.get::<_, i64>(23)? as u32,
                last_copied_ms: row.get(24)?,
                score: 0,
            };

            let mut entry = HotEntry {
                summary,
                content_hash: row.get(1)?,
                dhash: dhash_i64 as u64,
                char_mask: 0,
                ocr_text,
                haystack: Utf32String::default(),
            };
            entry.rebuild_haystack(&body_excerpt);
            Ok(entry)
        })?;

        let mut entries = Vec::new();
        for r in rows {
            entries.push(r?);
        }
        *self.hot_index.write() = entries;
        Ok(())
    }

    fn resolve_rel_path(&self, rel: &str) -> String {
        self.data_dir.join(rel).to_string_lossy().into_owned()
    }

    pub fn ingest_text(
        &self,
        text: &str,
        source_app: &str,
        source_bundle_id: &str,
    ) -> Result<IngestResult> {
        self.ingest_text_at(text, source_app, source_bundle_id, now_ms(), false, 1)
    }

    pub(crate) fn ingest_text_at(
        &self,
        text: &str,
        source_app: &str,
        source_bundle_id: &str,
        timestamp_ms: i64,
        pinned: bool,
        copies: u32,
    ) -> Result<IngestResult> {
        if text.trim().is_empty() {
            return Err(CrispError::InvalidInput("Empty clipboard text".into()));
        }

        let cls = classify_text(text, source_bundle_id);
        // If `classify_text` promoted a `file:///...` string to `ItemKind::File`, hash its canonical file path
        let hash_input = if let Some(ref fp) = cls.file_path {
            format!("file:{}", fp)
        } else {
            format!("text:{}", text)
        };
        let content_hash = blake3::hash(hash_input.as_bytes()).to_hex().to_string();

        if let Some(existing_id) = self.try_bump_existing(&content_hash, timestamp_ms, source_app, source_bundle_id)? {
            return Ok(IngestResult {
                id: existing_id,
                is_duplicate: true,
                needs_ocr: false,
                image_path: None,
            });
        }

        let preview_json = serde_json::to_string(&cls.preview_lines)?;
        let extra_files_json = if let Some(ref fp) = cls.file_path {
            serde_json::to_string(&vec![fp.clone()])?
        } else {
            "[]".to_string()
        };

        let id = {
            let conn = self.conn.lock();
            conn.execute(
                "INSERT INTO items (
                    content_hash, kind, title, subtitle, preview_json, full_text,
                    badge, source_app, source_bundle_id, byte_size, color_rgba,
                    file_path, extra_files_json, is_pinned, is_sensitive, copy_count,
                    char_count, line_count, first_copied_ms, last_copied_ms
                ) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13, ?14, ?15, ?16, ?17, ?18, ?19, ?20)",
                params![
                    content_hash,
                    cls.kind.as_str(),
                    cls.title,
                    cls.subtitle,
                    preview_json,
                    text,
                    cls.badge,
                    source_app,
                    source_bundle_id,
                    cls.byte_size as i64,
                    cls.color_rgba.map(|v| v as i64),
                    cls.file_path,
                    extra_files_json,
                    if pinned { 1i64 } else { 0i64 },
                    if cls.is_sensitive { 1i64 } else { 0i64 },
                    copies.max(1) as i64,
                    cls.char_count as i64,
                    cls.line_count as i64,
                    timestamp_ms,
                    timestamp_ms,
                ],
            )?;
            conn.last_insert_rowid()
        };

        let summary = ClipboardSummary {
            id,
            kind: cls.kind,
            title: cls.title,
            subtitle: cls.subtitle,
            preview_lines: cls.preview_lines,
            badge: cls.badge,
            source_app: source_app.to_string(),
            source_bundle_id: source_bundle_id.to_string(),
            byte_size: cls.byte_size,
            width: 0,
            height: 0,
            color_rgba: cls.color_rgba,
            thumb_path: None,
            image_path: None,
            file_path: cls.file_path,
            ocr_snippet: None,
            is_pinned: pinned,
            is_sensitive: cls.is_sensitive,
            copy_count: copies.max(1),
            char_count: cls.char_count,
            line_count: cls.line_count,
            last_copied_ms: timestamp_ms,
            score: 0,
        };

        let mut entry = HotEntry {
            summary,
            content_hash,
            dhash: 0,
            char_mask: 0,
            ocr_text: String::new(),
            haystack: Utf32String::default(),
        };
        let excerpt = truncate_chars(text, 300);
        entry.rebuild_haystack(&excerpt);

        self.insert_into_hot_index(entry);
        self.trim_retention_if_needed()?;

        Ok(IngestResult {
            id,
            is_duplicate: false,
            needs_ocr: false,
            image_path: None,
        })
    }

    pub fn ingest_files(
        &self,
        paths: &[String],
        source_app: &str,
        source_bundle_id: &str,
    ) -> Result<IngestResult> {
        if paths.is_empty() {
            return Err(CrispError::InvalidInput("Empty file list".into()));
        }
        let timestamp_ms = now_ms();
        let cls = classify_files(paths);
        let joined = paths.join("\n");
        let content_hash = blake3::hash(format!("file:{}", joined).as_bytes())
            .to_hex()
            .to_string();

        if let Some(existing_id) =
            self.try_bump_existing(&content_hash, timestamp_ms, source_app, source_bundle_id)?
        {
            return Ok(IngestResult {
                id: existing_id,
                is_duplicate: true,
                needs_ocr: false,
                image_path: None,
            });
        }

        let preview_json = serde_json::to_string(&cls.preview_lines)?;
        let extra_files_json = serde_json::to_string(paths)?;

        let id = {
            let conn = self.conn.lock();
            conn.execute(
                "INSERT INTO items (
                    content_hash, kind, title, subtitle, preview_json, full_text,
                    badge, source_app, source_bundle_id, byte_size,
                    file_path, extra_files_json, copy_count, char_count, line_count,
                    first_copied_ms, last_copied_ms
                ) VALUES (?1, 'file', ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, 1, ?12, ?13, ?14, ?14)",
                params![
                    content_hash,
                    cls.title,
                    cls.subtitle,
                    preview_json,
                    joined,
                    cls.badge,
                    source_app,
                    source_bundle_id,
                    cls.byte_size as i64,
                    cls.file_path,
                    extra_files_json,
                    cls.char_count as i64,
                    cls.line_count as i64,
                    timestamp_ms,
                ],
            )?;
            conn.last_insert_rowid()
        };

        let summary = ClipboardSummary {
            id,
            kind: ItemKind::File,
            title: cls.title,
            subtitle: cls.subtitle,
            preview_lines: cls.preview_lines,
            badge: cls.badge,
            source_app: source_app.to_string(),
            source_bundle_id: source_bundle_id.to_string(),
            byte_size: cls.byte_size,
            width: 0,
            height: 0,
            color_rgba: None,
            thumb_path: None,
            image_path: None,
            file_path: cls.file_path,
            ocr_snippet: None,
            is_pinned: false,
            is_sensitive: false,
            copy_count: 1,
            char_count: cls.char_count,
            line_count: cls.line_count,
            last_copied_ms: timestamp_ms,
            score: 0,
        };

        let mut entry = HotEntry {
            summary,
            content_hash,
            dhash: 0,
            char_mask: 0,
            ocr_text: String::new(),
            haystack: Utf32String::default(),
        };
        entry.rebuild_haystack(&truncate_chars(&joined, 300));
        self.insert_into_hot_index(entry);
        self.trim_retention_if_needed()?;

        Ok(IngestResult {
            id,
            is_duplicate: false,
            needs_ocr: false,
            image_path: None,
        })
    }

    #[allow(clippy::too_many_arguments)]
    pub fn ingest_image(
        &self,
        image_bytes: &[u8],
        thumb_bytes: &[u8],
        ext: &str,
        width: u32,
        height: u32,
        dhash: u64,
        source_app: &str,
        source_bundle_id: &str,
    ) -> Result<IngestResult> {
        self.ingest_image_at(
            image_bytes,
            thumb_bytes,
            ext,
            width,
            height,
            dhash,
            source_app,
            source_bundle_id,
            now_ms(),
            false,
            1,
        )
    }

    #[allow(clippy::too_many_arguments)]
    pub(crate) fn ingest_image_at(
        &self,
        image_bytes: &[u8],
        thumb_bytes: &[u8],
        ext: &str,
        width: u32,
        height: u32,
        dhash: u64,
        source_app: &str,
        source_bundle_id: &str,
        timestamp_ms: i64,
        pinned: bool,
        copies: u32,
    ) -> Result<IngestResult> {
        if image_bytes.is_empty() {
            return Err(CrispError::InvalidInput("Empty image payload".into()));
        }

        let content_hash = blake3::hash(image_bytes).to_hex().to_string();

        // 1. Exact BLAKE3 content deduplication
        if let Some(existing_id) =
            self.try_bump_existing(&content_hash, timestamp_ms, source_app, source_bundle_id)?
        {
            return Ok(IngestResult {
                id: existing_id,
                is_duplicate: true,
                needs_ocr: false,
                image_path: None,
            });
        }

        // 2. Perceptual near-duplicate guard for rapid consecutive screenshots (within 5s, same dimensions, Hamming <= 2)
        if dhash != 0 && width > 0 && height > 0 {
            let near_hash = {
                let index = self.hot_index.read();
                index
                    .iter()
                    .take(3)
                    .find(|e| {
                        e.summary.kind == ItemKind::Image
                            && e.summary.width == width
                            && e.summary.height == height
                            && e.dhash != 0
                            && (timestamp_ms - e.summary.last_copied_ms).abs() <= 5_000
                            && (e.dhash ^ dhash).count_ones() <= 2
                    })
                    .map(|e| e.content_hash.clone())
            };
            if let Some(nh) = near_hash {
                if let Some(existing_id) =
                    self.try_bump_existing(&nh, timestamp_ms, source_app, source_bundle_id)?
                {
                    return Ok(IngestResult {
                        id: existing_id,
                        is_duplicate: true,
                        needs_ocr: false,
                        image_path: None,
                    });
                }
            }
        }

        let clean_ext = match ext.trim_start_matches('.').to_ascii_lowercase().as_str() {
            "jpg" | "jpeg" => "jpg",
            "webp" => "webp",
            "tiff" | "tif" => "tiff",
            _ => "png",
        };

        let shard = &content_hash[0..2];
        fs::create_dir_all(self.cas_dir.join(shard))?;
        let image_rel = format!("cas/{}/{}.{}", shard, content_hash, clean_ext);
        let image_abs = self.data_dir.join(&image_rel);
        if !image_abs.exists() {
            fs::write(&image_abs, image_bytes)?;
        }

        let thumb_rel = if !thumb_bytes.is_empty() {
            let rel = format!("thumbs/{}.jpg", content_hash);
            let abs = self.data_dir.join(&rel);
            if !abs.exists() {
                fs::write(&abs, thumb_bytes)?;
            }
            rel
        } else {
            image_rel.clone()
        };

        let byte_size = image_bytes.len() as u64;
        let dim_label = if width > 0 && height > 0 {
            format!("{}×{}", width, height)
        } else {
            "Image".to_string()
        };

        let title = if !source_app.is_empty() {
            format!("{} Image ({})", source_app, dim_label)
        } else {
            format!("Image {}", dim_label)
        };
        let subtitle = format!("{} · {}", dim_label, format_bytes(byte_size));
        let badge = dim_label;
        let preview_lines = vec![subtitle.clone()];
        let preview_json = serde_json::to_string(&preview_lines)?;

        let id = {
            let conn = self.conn.lock();
            conn.execute(
                "INSERT INTO items (
                    content_hash, kind, title, subtitle, preview_json,
                    badge, source_app, source_bundle_id, byte_size, width, height, dhash,
                    thumb_rel, image_rel, is_pinned, copy_count, first_copied_ms, last_copied_ms
                ) VALUES (?1, 'image', ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13, ?14, ?15, ?16, ?16)",
                params![
                    content_hash,
                    title,
                    subtitle,
                    preview_json,
                    badge,
                    source_app,
                    source_bundle_id,
                    byte_size as i64,
                    width as i64,
                    height as i64,
                    dhash as i64,
                    thumb_rel,
                    image_rel,
                    if pinned { 1i64 } else { 0i64 },
                    copies.max(1) as i64,
                    timestamp_ms,
                ],
            )?;
            conn.last_insert_rowid()
        };

        let image_abs_str = image_abs.to_string_lossy().into_owned();
        let thumb_abs_str = self.resolve_rel_path(&thumb_rel);

        let summary = ClipboardSummary {
            id,
            kind: ItemKind::Image,
            title,
            subtitle,
            preview_lines,
            badge,
            source_app: source_app.to_string(),
            source_bundle_id: source_bundle_id.to_string(),
            byte_size,
            width,
            height,
            color_rgba: None,
            thumb_path: Some(thumb_abs_str),
            image_path: Some(image_abs_str.clone()),
            file_path: None,
            ocr_snippet: None,
            is_pinned: pinned,
            is_sensitive: false,
            copy_count: copies.max(1),
            char_count: 0,
            line_count: 1,
            last_copied_ms: timestamp_ms,
            score: 0,
        };

        let mut entry = HotEntry {
            summary,
            content_hash,
            dhash,
            char_mask: 0,
            ocr_text: String::new(),
            haystack: Utf32String::default(),
        };
        entry.rebuild_haystack("");
        self.insert_into_hot_index(entry);
        self.trim_retention_if_needed()?;

        Ok(IngestResult {
            id,
            is_duplicate: false,
            needs_ocr: true,
            image_path: Some(image_abs_str),
        })
    }

    pub fn update_ocr_text(&self, id: i64, ocr_text: &str) -> Result<bool> {
        let cleaned = ocr_text.trim();
        {
            let conn = self.conn.lock();
            let updated = conn.execute(
                "UPDATE items SET ocr_text = ?1 WHERE id = ?2",
                params![cleaned, id],
            )?;
            if updated == 0 {
                return Ok(false);
            }
        }

        let mut index = self.hot_index.write();
        if let Some(entry) = index.iter_mut().find(|e| e.summary.id == id) {
            entry.ocr_text = cleaned.to_string();
            // Also enrich image preview line with first clean OCR line so images show readable context immediately!
            if entry.summary.kind == ItemKind::Image && !cleaned.is_empty() {
                let first_ocr_line = cleaned
                    .lines()
                    .map(|l| l.trim())
                    .find(|l| !l.is_empty())
                    .map(|l| truncate_chars(l, 90))
                    .unwrap_or_default();
                if !first_ocr_line.is_empty() {
                    entry.summary.preview_lines = vec![first_ocr_line.clone()];
                    let preview_json =
                        serde_json::to_string(&entry.summary.preview_lines).unwrap_or_default();
                    let conn = self.conn.lock();
                    let _ = conn.execute(
                        "UPDATE items SET preview_json = ?1 WHERE id = ?2",
                        params![preview_json, id],
                    );
                }
            }
            entry.rebuild_haystack("");
        }
        Ok(true)
    }

    pub fn search(&self, query: &str, filter: FilterTab, limit: usize) -> SearchResponse {
        let started = Instant::now();
        let limit = limit.clamp(1, 500);
        let trimmed_query = query.trim();

        let index = self.hot_index.read();

        if trimmed_query.is_empty() {
            let mut items = Vec::with_capacity(limit.min(index.len()));
            let mut total_matched = 0usize;
            for entry in index.iter() {
                if filter.matches(entry.summary.kind, entry.summary.is_pinned) {
                    total_matched += 1;
                    if items.len() < limit {
                        items.push(entry.summary.clone());
                    }
                }
            }
            let elapsed_micros = started.elapsed().as_micros() as u64;
            self.last_search_micros
                .store(elapsed_micros, Ordering::Relaxed);
            return SearchResponse {
                items,
                total_matched,
                elapsed_micros,
            };
        }

        let query_mask = compute_char_bloom_mask(trimmed_query);

        let mut scored: Vec<(u32, i64, usize)> = if index.len() >= 8_192 {
            // Parallel lock-free chunk scoring across CPU cores for huge 10k-100k histories
            let threads = std::thread::available_parallelism()
                .map(|n| n.get().min(8))
                .unwrap_or(4);
            let chunk_size = (index.len() + threads - 1) / threads;
            std::thread::scope(|s| {
                let mut handles = Vec::with_capacity(threads);
                for (chunk_idx, chunk) in index.chunks(chunk_size).enumerate() {
                    let base_offset = chunk_idx * chunk_size;
                    handles.push(s.spawn(move || {
                        let local_pattern = Pattern::parse(
                            trimmed_query,
                            CaseMatching::Smart,
                            Normalization::Smart,
                        );
                        let mut local_matcher = Matcher::new(Config::DEFAULT);
                        let mut local_hits = Vec::new();
                        for (offset, entry) in chunk.iter().enumerate() {
                            if (entry.char_mask & query_mask) != query_mask {
                                continue;
                            }
                            if !filter.matches(entry.summary.kind, entry.summary.is_pinned) {
                                continue;
                            }
                            if let Some(mut score) =
                                local_pattern.score(entry.haystack.slice(..), &mut local_matcher)
                            {
                                if entry.summary.is_pinned {
                                    score = score.saturating_add(45);
                                }
                                local_hits.push((
                                    score,
                                    entry.summary.last_copied_ms,
                                    base_offset + offset,
                                ));
                            }
                        }
                        local_hits
                    }));
                }
                let mut merged = Vec::with_capacity(256);
                for h in handles {
                    if let Ok(mut part) = h.join() {
                        merged.append(&mut part);
                    }
                }
                merged
            })
        } else {
            let pattern = Pattern::parse(trimmed_query, CaseMatching::Smart, Normalization::Smart);
            let mut matcher = Matcher::new(Config::DEFAULT);
            let mut hits = Vec::with_capacity(256);
            for (idx, entry) in index.iter().enumerate() {
                if (entry.char_mask & query_mask) != query_mask {
                    continue;
                }
                if !filter.matches(entry.summary.kind, entry.summary.is_pinned) {
                    continue;
                }
                if let Some(mut score) = pattern.score(entry.haystack.slice(..), &mut matcher) {
                    if entry.summary.is_pinned {
                        score = score.saturating_add(45);
                    }
                    hits.push((score, entry.summary.last_copied_ms, idx));
                }
            }
            hits
        };

        let total_matched = scored.len();
        if scored.len() > limit {
            scored.select_nth_unstable_by(limit, |a, b| {
                b.0.cmp(&a.0).then_with(|| b.1.cmp(&a.1))
            });
            scored.truncate(limit);
        }
        scored.sort_unstable_by(|a, b| b.0.cmp(&a.0).then_with(|| b.1.cmp(&a.1)));

        let query_lower = trimmed_query.to_lowercase();
        let first_token = query_lower.split_whitespace().next().unwrap_or("");

        let mut items = Vec::with_capacity(scored.len());
        for (score, _, idx) in scored {
            let entry = &index[idx];
            let mut item = entry.summary.clone();
            item.score = score;
            if item.kind == ItemKind::Image && !entry.ocr_text.is_empty() && !first_token.is_empty()
            {
                item.ocr_snippet = extract_ocr_snippet(&entry.ocr_text, first_token);
            }
            items.push(item);
        }

        let elapsed_micros = started.elapsed().as_micros() as u64;
        self.last_search_micros
            .store(elapsed_micros, Ordering::Relaxed);

        SearchResponse {
            items,
            total_matched,
            elapsed_micros,
        }
    }

    pub fn get_detail(&self, id: i64) -> Result<Option<ClipboardDetail>> {
        let summary_opt = {
            let index = self.hot_index.read();
            index
                .iter()
                .find(|e| e.summary.id == id)
                .map(|e| (e.summary.clone(), e.content_hash.clone(), e.ocr_text.clone()))
        };

        let Some((summary, content_hash, cached_ocr)) = summary_opt else {
            return Ok(None);
        };

        let conn = self.conn.lock();
        let row_opt: Option<(String, String, i64, String)> = conn
            .query_row(
                "SELECT full_text, ocr_text, first_copied_ms, extra_files_json FROM items WHERE id = ?1",
                params![id],
                |row| Ok((row.get(0)?, row.get(1)?, row.get(2)?, row.get(3)?)),
            )
            .optional()?;

        let Some((full_text, db_ocr, first_copied_ms, extra_files_json)) = row_opt else {
            return Ok(None);
        };

        let extra_files: Vec<String> = serde_json::from_str(&extra_files_json).unwrap_or_default();
        let ocr_text = if !cached_ocr.is_empty() {
            cached_ocr
        } else {
            db_ocr
        };

        Ok(Some(ClipboardDetail {
            summary,
            full_text,
            ocr_text,
            content_hash,
            first_copied_ms,
            extra_files,
        }))
    }

    pub fn touch_item(&self, id: i64) -> Result<bool> {
        let ts = now_ms();
        {
            let conn = self.conn.lock();
            let changed = conn.execute(
                "UPDATE items SET last_copied_ms = ?1, copy_count = copy_count + 1 WHERE id = ?2",
                params![ts, id],
            )?;
            if changed == 0 {
                return Ok(false);
            }
        }

        let mut index = self.hot_index.write();
        if let Some(pos) = index.iter().position(|e| e.summary.id == id) {
            let mut entry = index.remove(pos);
            entry.summary.last_copied_ms = ts;
            entry.summary.copy_count = entry.summary.copy_count.saturating_add(1);
            insert_sorted(&mut index, entry);
        }
        Ok(true)
    }

    pub fn toggle_pin(&self, id: i64) -> Result<bool> {
        let new_pin = {
            let conn = self.conn.lock();
            let cur: Option<i64> = conn
                .query_row(
                    "SELECT is_pinned FROM items WHERE id = ?1",
                    params![id],
                    |r| r.get(0),
                )
                .optional()?;
            let Some(c) = cur else {
                return Ok(false);
            };
            let next = if c == 0 { 1i64 } else { 0i64 };
            conn.execute(
                "UPDATE items SET is_pinned = ?1 WHERE id = ?2",
                params![next, id],
            )?;
            next != 0
        };

        let mut index = self.hot_index.write();
        if let Some(pos) = index.iter().position(|e| e.summary.id == id) {
            let mut entry = index.remove(pos);
            entry.summary.is_pinned = new_pin;
            insert_sorted(&mut index, entry);
        }
        Ok(new_pin)
    }

    pub fn delete_item(&self, id: i64) -> Result<bool> {
        let deleted_rels: Option<(Option<String>, Option<String>)> = {
            let conn = self.conn.lock();
            let rels = conn
                .query_row(
                    "SELECT image_rel, thumb_rel FROM items WHERE id = ?1",
                    params![id],
                    |r| Ok((r.get(0)?, r.get(1)?)),
                )
                .optional()?;
            if rels.is_none() {
                return Ok(false);
            }
            conn.execute("DELETE FROM items WHERE id = ?1", params![id])?;
            rels
        };

        {
            let mut index = self.hot_index.write();
            if let Some(pos) = index.iter().position(|e| e.summary.id == id) {
                index.remove(pos);
            }
        }

        if let Some((img_rel, thumb_rel)) = deleted_rels {
            self.remove_rel_if_unreferenced(img_rel.as_deref())?;
            self.remove_rel_if_unreferenced(thumb_rel.as_deref())?;
        }
        Ok(true)
    }

    pub fn clear_unpinned(&self) -> Result<usize> {
        let deleted = {
            let conn = self.conn.lock();
            conn.execute("DELETE FROM items WHERE is_pinned = 0", [])?
        };
        {
            let mut index = self.hot_index.write();
            index.retain(|e| e.summary.is_pinned);
        }
        self.sweep_orphan_cas_files()?;
        Ok(deleted)
    }

    pub fn stats(&self) -> EngineStats {
        let (total_items, pinned_items, image_items, file_items) = {
            let index = self.hot_index.read();
            let total = index.len();
            let mut pinned = 0;
            let mut images = 0;
            let mut files = 0;
            for e in index.iter() {
                if e.summary.is_pinned {
                    pinned += 1;
                }
                if e.summary.kind == ItemKind::Image {
                    images += 1;
                } else if e.summary.kind == ItemKind::File {
                    files += 1;
                }
            }
            (total, pinned, images, files)
        };

        let db_bytes = fs::metadata(&self.db_path).map(|m| m.len()).unwrap_or(0);
        let cas_bytes = dir_size(&self.cas_dir) + dir_size(&self.thumbs_dir);

        EngineStats {
            total_items,
            pinned_items,
            image_items,
            file_items,
            cas_bytes,
            db_bytes,
            last_search_micros: self.last_search_micros.load(Ordering::Relaxed),
        }
    }

    pub fn import_maccy_db<P: AsRef<Path>>(&self, maccy_sqlite_path: P) -> Result<ImportReport> {
        crate::maccy::import_from_maccy(self, maccy_sqlite_path.as_ref())
    }

    fn try_bump_existing(
        &self,
        content_hash: &str,
        timestamp_ms: i64,
        source_app: &str,
        source_bundle_id: &str,
    ) -> Result<Option<i64>> {
        let existing_id: Option<i64> = {
            let conn = self.conn.lock();
            let id_opt: Option<i64> = conn
                .query_row(
                    "SELECT id FROM items WHERE content_hash = ?1",
                    params![content_hash],
                    |r| r.get(0),
                )
                .optional()?;

            if let Some(id) = id_opt {
                if !source_app.is_empty() {
                    conn.execute(
                        "UPDATE items
                         SET last_copied_ms = MAX(last_copied_ms, ?1),
                             copy_count = copy_count + 1,
                             source_app = ?2,
                             source_bundle_id = ?3
                         WHERE id = ?4",
                        params![timestamp_ms, source_app, source_bundle_id, id],
                    )?;
                } else {
                    conn.execute(
                        "UPDATE items
                         SET last_copied_ms = MAX(last_copied_ms, ?1),
                             copy_count = copy_count + 1
                         WHERE id = ?2",
                        params![timestamp_ms, id],
                    )?;
                }
            }
            id_opt
        };

        if let Some(id) = existing_id {
            let mut index = self.hot_index.write();
            if let Some(pos) = index.iter().position(|e| e.summary.id == id) {
                let mut entry = index.remove(pos);
                entry.summary.last_copied_ms = entry.summary.last_copied_ms.max(timestamp_ms);
                entry.summary.copy_count = entry.summary.copy_count.saturating_add(1);
                if !source_app.is_empty() {
                    entry.summary.source_app = source_app.to_string();
                    entry.summary.source_bundle_id = source_bundle_id.to_string();
                }
                insert_sorted(&mut index, entry);
            }
        }

        Ok(existing_id)
    }

    fn insert_into_hot_index(&self, entry: HotEntry) {
        let mut index = self.hot_index.write();
        insert_sorted(&mut index, entry);
    }

    fn trim_retention_if_needed(&self) -> Result<()> {
        let max_items = self.max_items.load(Ordering::Relaxed) as usize;
        let current_len = self.hot_index.read().len();
        if current_len <= max_items + 50 {
            return Ok(());
        }

        let ids_to_remove: Vec<i64> = {
            let index = self.hot_index.read();
            index
                .iter()
                .rev()
                .filter(|e| !e.summary.is_pinned)
                .take(current_len.saturating_sub(max_items))
                .map(|e| e.summary.id)
                .collect()
        };

        if ids_to_remove.is_empty() {
            return Ok(());
        }

        {
            let mut conn = self.conn.lock();
            let tx = conn.transaction()?;
            {
                let mut stmt = tx.prepare("DELETE FROM items WHERE id = ?1")?;
                for id in &ids_to_remove {
                    stmt.execute(params![id])?;
                }
            }
            tx.commit()?;
        }

        let remove_set: HashSet<i64> = ids_to_remove.into_iter().collect();
        {
            let mut index = self.hot_index.write();
            index.retain(|e| !remove_set.contains(&e.summary.id));
        }
        self.sweep_orphan_cas_files()?;
        Ok(())
    }

    fn remove_rel_if_unreferenced(&self, rel_opt: Option<&str>) -> Result<()> {
        let Some(rel) = rel_opt else {
            return Ok(());
        };
        let count: i64 = {
            let conn = self.conn.lock();
            conn.query_row(
                "SELECT COUNT(*) FROM items WHERE image_rel = ?1 OR thumb_rel = ?1",
                params![rel],
                |r| r.get(0),
            )?
        };
        if count == 0 {
            let _ = fs::remove_file(self.data_dir.join(rel));
        }
        Ok(())
    }

    fn sweep_orphan_cas_files(&self) -> Result<()> {
        let referenced: HashSet<PathBuf> = {
            let conn = self.conn.lock();
            let mut stmt =
                conn.prepare("SELECT image_rel, thumb_rel FROM items WHERE kind = 'image'")?;
            let rows = stmt.query_map([], |r| {
                Ok((r.get::<_, Option<String>>(0)?, r.get::<_, Option<String>>(1)?))
            })?;
            let mut set = HashSet::new();
            for row in rows {
                let (img, th) = row?;
                if let Some(i) = img {
                    set.insert(self.data_dir.join(i));
                }
                if let Some(t) = th {
                    set.insert(self.data_dir.join(t));
                }
            }
            set
        };

        sweep_dir(&self.cas_dir, &referenced);
        sweep_dir(&self.thumbs_dir, &referenced);
        Ok(())
    }
}

fn insert_sorted(index: &mut Vec<HotEntry>, entry: HotEntry) {
    let pos = index
        .binary_search_by(|probe| {
            entry
                .summary
                .is_pinned
                .cmp(&probe.summary.is_pinned)
                .then_with(|| entry.summary.last_copied_ms.cmp(&probe.summary.last_copied_ms))
        })
        .unwrap_or_else(|e| e);
    index.insert(pos, entry);
}

fn extract_ocr_snippet(ocr_text: &str, query_lower_token: &str) -> Option<String> {
    for line in ocr_text.lines() {
        let trimmed = line.trim();
        if trimmed.is_empty() {
            continue;
        }
        if trimmed.to_lowercase().contains(query_lower_token) {
            return Some(truncate_chars(trimmed, 68));
        }
    }
    ocr_text
        .lines()
        .map(|l| l.trim())
        .find(|l| !l.is_empty())
        .map(|l| truncate_chars(l, 68))
}

fn sweep_dir(dir: &Path, keep: &HashSet<PathBuf>) {
    let Ok(entries) = fs::read_dir(dir) else {
        return;
    };
    for entry in entries.flatten() {
        let path = entry.path();
        if path.is_dir() {
            sweep_dir(&path, keep);
        } else if !keep.contains(&path) {
            let _ = fs::remove_file(&path);
        }
    }
}

fn dir_size(dir: &Path) -> u64 {
    let Ok(entries) = fs::read_dir(dir) else {
        return 0;
    };
    let mut sum = 0u64;
    for entry in entries.flatten() {
        let path = entry.path();
        if path.is_dir() {
            sum = sum.saturating_add(dir_size(&path));
        } else if let Ok(meta) = entry.metadata() {
            sum = sum.saturating_add(meta.len());
        }
    }
    sum
}

pub fn now_ms() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis() as i64)
        .unwrap_or(0)
}
