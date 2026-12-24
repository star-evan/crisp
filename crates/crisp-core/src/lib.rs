pub mod classifier;
pub mod engine;
pub mod ffi;
pub mod models;

pub use engine::{CrispEngine, CrispError, Result};
pub use models::{
    ClipboardDetail, ClipboardSummary, EngineStats, FilterTab, IngestResult, ItemKind,
    SearchResponse,
};

#[cfg(test)]
mod tests {
    use super::*;
    use std::path::PathBuf;
    use std::sync::atomic::{AtomicU64, Ordering};

    static TMP_COUNTER: AtomicU64 = AtomicU64::new(0);

    fn temp_dir(name: &str) -> PathBuf {
        let id = TMP_COUNTER.fetch_add(1, Ordering::Relaxed);
        let dir = std::env::temp_dir().join(format!(
            "crisp_test_{}_{}_{}",
            name,
            std::process::id(),
            id
        ));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        dir
    }

    #[test]
    fn test_file_url_and_color_and_secret_classification() {
        let dir = temp_dir("classify");
        let engine = CrispEngine::open(&dir).unwrap();

        // 1. `file://` URL with Chinese & spaces
        let r1 = engine
            .ingest_text(
                "file:///Users/evan/Downloads/截屏 2026-12-21 18.06.18.png",
                "Finder",
                "com.apple.finder",
            )
            .unwrap();
        let d1 = engine.get_detail(r1.id).unwrap().unwrap();
        assert_eq!(d1.summary.kind, ItemKind::File);
        assert_eq!(d1.summary.title, "截屏 2026-12-21 18.06.18.png");
        assert_eq!(d1.summary.badge, "IMG · PNG");
        assert_eq!(
            d1.summary.file_path.as_deref(),
            Some("/Users/evan/Downloads/截屏 2026-12-21 18.06.18.png")
        );

        // 2. Color hex
        let r2 = engine
            .ingest_text("#4F46E5", "Figma", "com.figma.Desktop")
            .unwrap();
        let d2 = engine.get_detail(r2.id).unwrap().unwrap();
        assert_eq!(d2.summary.kind, ItemKind::Color);
        assert_eq!(d2.summary.color_rgba, Some(0x4F46E5FF));

        // 3. Sensitive OpenAI key masking
        let r3 = engine
            .ingest_text(
                "sk-proj-abc1234567890XYZsecretTokenValue9988",
                "Ghostty",
                "com.mitchellh.ghostty",
            )
            .unwrap();
        let d3 = engine.get_detail(r3.id).unwrap().unwrap();
        assert!(d3.summary.is_sensitive);
        assert!(d3.summary.preview_lines[0].contains("••••••••"));
        // Full text remains intact for pasting
        assert_eq!(
            d3.full_text,
            "sk-proj-abc1234567890XYZsecretTokenValue9988"
        );

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn test_image_blake3_cas_and_perceptual_dedup_and_ocr_search() {
        let dir = temp_dir("image_ocr");
        let engine = CrispEngine::open(&dir).unwrap();

        let fake_png_1 = b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR\x00\x00\x07\x80\x00\x00\x04\x38payload_one";
        let res1 = engine
            .ingest_image(
                fake_png_1,
                b"thumb1",
                "png",
                1920,
                1080,
                0b10101010_11110000,
                "CleanShot X",
                "pl.maketheweb.cleanshotx",
            )
            .unwrap();
        assert!(!res1.is_duplicate);
        assert!(res1.needs_ocr);

        // Consecutive near-identical screenshot (1 bit difference in dhash, same 1920x1080 within 5s)
        let fake_png_near = b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR\x00\x00\x07\x80\x00\x00\x04\x38payload_two_slight_meta";
        let res2 = engine
            .ingest_image(
                fake_png_near,
                b"thumb2",
                "png",
                1920,
                1080,
                0b10101010_11110001,
                "CleanShot X",
                "pl.maketheweb.cleanshotx",
            )
            .unwrap();
        assert!(res2.is_duplicate);
        assert_eq!(res2.id, res1.id);

        // Attach Apple Vision OCR text and search for CJK + English text inside the image!
        engine
            .update_ocr_text(
                res1.id,
                "anti-defensive-writing\ninformation-presentation\n本机精准验证矩阵",
            )
            .unwrap();

        let hits = engine.search("information-pres", FilterTab::All, 20);
        assert_eq!(hits.total_matched, 1);
        assert_eq!(hits.items[0].id, res1.id);
        assert_eq!(
            hits.items[0].ocr_snippet.as_deref(),
            Some("information-presentation")
        );

        let cjk_hits = engine.search("精准验证", FilterTab::Images, 20);
        assert_eq!(cjk_hits.total_matched, 1);
        assert_eq!(cjk_hits.items[0].id, res1.id);

        let _ = std::fs::remove_dir_all(&dir);
    }
}
