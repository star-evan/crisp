use std::collections::HashMap;
use std::path::Path;

use rusqlite::{Connection, OpenFlags};

use crate::engine::{now_ms, CrispEngine, CrispError, Result};
use crate::models::ImportReport;

/// Apple CoreData reference date (2001-01-01 00:00:00 UTC) offset from Unix epoch in seconds.
const COREDATA_EPOCH_OFFSET_SECS: f64 = 978_307_200.0;

struct RawMaccyItem {
    application: String,
    last_copied_ms: i64,
    copies: u32,
    is_pinned: bool,
    plain_text: Option<String>,
    file_url: Option<String>,
    image_bytes: Option<(Vec<u8>, &'static str)>,
}

pub fn import_from_maccy(engine: &CrispEngine, sqlite_path: &Path) -> Result<ImportReport> {
    if !sqlite_path.exists() {
        return Err(CrispError::InvalidInput(format!(
            "Maccy database not found at {}",
            sqlite_path.display()
        )));
    }

    let maccy_conn = Connection::open_with_flags(
        sqlite_path,
        OpenFlags::SQLITE_OPEN_READ_ONLY | OpenFlags::SQLITE_OPEN_NO_MUTEX,
    )?;

    // Check that ZHISTORYITEM and ZHISTORYITEMCONTENT exist (Maccy CoreData / SwiftData schema)
    let has_tables: i64 = maccy_conn.query_row(
        "SELECT COUNT(*) FROM sqlite_master WHERE type='table' AND name IN ('ZHISTORYITEM', 'ZHISTORYITEMCONTENT')",
        [],
        |r| r.get(0),
    )?;
    if has_tables < 2 {
        return Err(CrispError::InvalidInput(
            "Selected SQLite file does not match Maccy's ZHISTORYITEM schema".into(),
        ));
    }

    let mut items_map: HashMap<i64, RawMaccyItem> = HashMap::new();
    let mut ordered_pks: Vec<i64> = Vec::new();

    {
        let mut stmt = maccy_conn.prepare(
            "SELECT Z_PK,
                    COALESCE(ZAPPLICATION, ''),
                    COALESCE(ZLASTCOPIEDAT, 0.0),
                    COALESCE(ZNUMBEROFCOPIES, 1),
                    COALESCE(ZPIN, '')
             FROM ZHISTORYITEM
             ORDER BY ZLASTCOPIEDAT ASC",
        )?;
        let rows = stmt.query_map([], |row| {
            let pk: i64 = row.get(0)?;
            let app_bundle: String = row.get(1)?;
            let core_ts: f64 = row.get(2)?;
            let copies: i64 = row.get(3)?;
            let pin: String = row.get(4)?;

            let unix_ms = if core_ts > 1_000_000.0 {
                ((core_ts + COREDATA_EPOCH_OFFSET_SECS) * 1000.0) as i64
            } else {
                now_ms()
            };

            Ok((
                pk,
                RawMaccyItem {
                    application: app_bundle,
                    last_copied_ms: unix_ms,
                    copies: copies.max(1) as u32,
                    is_pinned: !pin.trim().is_empty(),
                    plain_text: None,
                    file_url: None,
                    image_bytes: None,
                },
            ))
        })?;

        for row in rows {
            let (pk, item) = row?;
            ordered_pks.push(pk);
            items_map.insert(pk, item);
        }
    }

    {
        // Detect foreign-key column name in ZHISTORYITEMCONTENT (CoreData `ZITEM` vs SwiftData `ZITEM`/`ZHISTORYITEM`)
        let mut fk_col = "ZITEM".to_string();
        if let Ok(mut pragma_stmt) = maccy_conn.prepare("PRAGMA table_info(ZHISTORYITEMCONTENT)") {
            if let Ok(cols) = pragma_stmt.query_map([], |r| r.get::<_, String>(1)) {
                let col_names: Vec<String> = cols.flatten().collect();
                if !col_names.iter().any(|c| c.eq_ignore_ascii_case("ZITEM")) {
                    if let Some(alt) = col_names
                        .iter()
                        .find(|c| c.eq_ignore_ascii_case("ZHISTORYITEM") || c.eq_ignore_ascii_case("Z1ITEM"))
                    {
                        fk_col = alt.clone();
                    }
                }
            }
        }

        let sql = format!(
            "SELECT {fk}, COALESCE(ZTYPE, ''), ZVALUE FROM ZHISTORYITEMCONTENT WHERE {fk} IS NOT NULL",
            fk = fk_col
        );
        let mut content_stmt = maccy_conn.prepare(&sql)?;
        let rows = content_stmt.query_map([], |row| {
            let item_pk: i64 = row.get(0)?;
            let uti: String = row.get(1)?;
            let blob_opt: Option<Vec<u8>> = row.get(2)?;
            Ok((item_pk, uti, blob_opt))
        })?;

        for row in rows {
            let (item_pk, uti, Some(bytes)) = row? else {
                continue;
            };
            if bytes.is_empty() {
                continue;
            }
            let Some(item) = items_map.get_mut(&item_pk) else {
                continue;
            };

            match uti.as_str() {
                "public.utf8-plain-text" | "public.text" => {
                    if let Ok(s) = String::from_utf8(bytes) {
                        if !s.trim().is_empty() {
                            item.plain_text = Some(s);
                        }
                    }
                }
                "public.file-url" => {
                    if let Ok(s) = String::from_utf8(bytes) {
                        if !s.trim().is_empty() {
                            item.file_url = Some(s);
                        }
                    }
                }
                "public.png" => {
                    item.image_bytes = Some((bytes, "png"));
                }
                "public.jpeg" => {
                    if item.image_bytes.is_none() {
                        item.image_bytes = Some((bytes, "jpg"));
                    }
                }
                "public.tiff" => {
                    if item.image_bytes.is_none() {
                        item.image_bytes = Some((bytes, "tiff"));
                    }
                }
                _ => {}
            }
        }
    }

    let mut report = ImportReport {
        scanned: ordered_pks.len(),
        imported: 0,
        duplicates_merged: 0,
        images_imported: 0,
    };

    for pk in ordered_pks {
        let Some(raw) = items_map.remove(&pk) else {
            continue;
        };
        let app_short = bundle_id_to_short_name(&raw.application);

        if let Some((img_bytes, ext)) = raw.image_bytes {
            let (w, h) = probe_image_dimensions(&img_bytes).unwrap_or((0, 0));
            if let Ok(res) = engine.ingest_image_at(
                &img_bytes,
                &[],
                ext,
                w,
                h,
                0,
                &app_short,
                &raw.application,
                raw.last_copied_ms,
                raw.is_pinned,
                raw.copies,
            ) {
                if res.is_duplicate {
                    report.duplicates_merged += 1;
                } else {
                    report.imported += 1;
                    report.images_imported += 1;
                }
            }
        } else if let Some(file_url) = raw.file_url {
            if let Ok(res) = engine.ingest_text_at(
                &file_url,
                &app_short,
                &raw.application,
                raw.last_copied_ms,
                raw.is_pinned,
                raw.copies,
            ) {
                if res.is_duplicate {
                    report.duplicates_merged += 1;
                } else {
                    report.imported += 1;
                }
            }
        } else if let Some(text) = raw.plain_text {
            if let Ok(res) = engine.ingest_text_at(
                &text,
                &app_short,
                &raw.application,
                raw.last_copied_ms,
                raw.is_pinned,
                raw.copies,
            ) {
                if res.is_duplicate {
                    report.duplicates_merged += 1;
                } else {
                    report.imported += 1;
                }
            }
        }
    }

    Ok(report)
}

fn bundle_id_to_short_name(bundle_id: &str) -> String {
    if bundle_id.is_empty() {
        return String::new();
    }
    bundle_id
        .rsplit('.')
        .next()
        .unwrap_or(bundle_id)
        .to_string()
}

fn probe_image_dimensions(bytes: &[u8]) -> Option<(u32, u32)> {
    // Fast PNG IHDR header probe (zero image crate dependency needed!)
    if bytes.len() >= 24 && &bytes[0..8] == b"\x89PNG\r\n\x1a\n" {
        let w = u32::from_be_bytes([bytes[16], bytes[17], bytes[18], bytes[19]]);
        let h = u32::from_be_bytes([bytes[20], bytes[21], bytes[22], bytes[23]]);
        return Some((w, h));
    }
    None
}
