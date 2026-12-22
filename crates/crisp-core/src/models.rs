use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ItemKind {
    Text,
    Code,
    Link,
    Color,
    Image,
    File,
}

impl ItemKind {
    pub fn as_str(&self) -> &'static str {
        match self {
            ItemKind::Text => "text",
            ItemKind::Code => "code",
            ItemKind::Link => "link",
            ItemKind::Color => "color",
            ItemKind::Image => "image",
            ItemKind::File => "file",
        }
    }

    pub fn from_str(s: &str) -> Self {
        match s {
            "code" => ItemKind::Code,
            "link" => ItemKind::Link,
            "color" => ItemKind::Color,
            "image" => ItemKind::Image,
            "file" => ItemKind::File,
            _ => ItemKind::Text,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
#[repr(u8)]
pub enum FilterTab {
    All = 0,
    Images = 1,
    Text = 2,
    Files = 3,
    LinksColors = 4,
    Pinned = 5,
}

impl FilterTab {
    pub fn from_u8(v: u8) -> Self {
        match v {
            1 => FilterTab::Images,
            2 => FilterTab::Text,
            3 => FilterTab::Files,
            4 => FilterTab::LinksColors,
            5 => FilterTab::Pinned,
            _ => FilterTab::All,
        }
    }

    pub fn matches(&self, kind: ItemKind, is_pinned: bool) -> bool {
        match self {
            FilterTab::All => true,
            FilterTab::Images => kind == ItemKind::Image,
            FilterTab::Text => matches!(kind, ItemKind::Text | ItemKind::Code),
            FilterTab::Files => kind == ItemKind::File,
            FilterTab::LinksColors => matches!(kind, ItemKind::Link | ItemKind::Color),
            FilterTab::Pinned => is_pinned,
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ClipboardSummary {
    pub id: i64,
    pub kind: ItemKind,
    pub title: String,
    pub subtitle: String,
    pub preview_lines: Vec<String>,
    pub badge: String,
    pub source_app: String,
    pub source_bundle_id: String,
    pub byte_size: u64,
    pub width: u32,
    pub height: u32,
    pub color_rgba: Option<u32>,
    pub thumb_path: Option<String>,
    pub image_path: Option<String>,
    pub file_path: Option<String>,
    pub ocr_snippet: Option<String>,
    pub is_pinned: bool,
    pub is_sensitive: bool,
    pub copy_count: u32,
    pub last_copied_ms: i64,
    pub char_count: u32,
    pub line_count: u32,
    pub score: u32,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SearchResponse {
    pub items: Vec<ClipboardSummary>,
    pub total_matched: usize,
    pub elapsed_micros: u64,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ClipboardDetail {
    pub summary: ClipboardSummary,
    pub full_text: String,
    pub ocr_text: String,
    pub content_hash: String,
    pub first_copied_ms: i64,
    pub extra_files: Vec<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct IngestResult {
    pub id: i64,
    pub is_duplicate: bool,
    pub needs_ocr: bool,
    pub image_path: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct EngineStats {
    pub total_items: usize,
    pub pinned_items: usize,
    pub image_items: usize,
    pub file_items: usize,
    pub cas_bytes: u64,
    pub db_bytes: u64,
    pub last_search_micros: u64,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ImportReport {
    pub scanned: usize,
    pub imported: usize,
    pub duplicates_merged: usize,
    pub images_imported: usize,
}
