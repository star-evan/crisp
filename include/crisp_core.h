#ifndef CRISP_CORE_H
#define CRISP_CORE_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct CrispHandle CrispHandle;

CrispHandle *crisp_engine_open(const char *data_dir);
void crisp_engine_close(CrispHandle *handle);
void crisp_string_free(char *ptr);

void crisp_engine_set_max_items(CrispHandle *handle, size_t max_items);

char *crisp_engine_ingest_text(
    CrispHandle *handle,
    const char *text,
    const char *source_app,
    const char *source_bundle_id
);

char *crisp_engine_ingest_files(
    CrispHandle *handle,
    const char *paths_newline_joined,
    const char *source_app,
    const char *source_bundle_id
);

char *crisp_engine_ingest_image(
    CrispHandle *handle,
    const uint8_t *image_ptr,
    size_t image_len,
    const uint8_t *thumb_ptr,
    size_t thumb_len,
    const char *ext,
    uint32_t width,
    uint32_t height,
    uint64_t dhash,
    const char *source_app,
    const char *source_bundle_id
);

bool crisp_engine_update_ocr(
    CrispHandle *handle,
    int64_t item_id,
    const char *ocr_text
);

char *crisp_engine_search(
    CrispHandle *handle,
    const char *query,
    uint8_t filter_tab,
    size_t limit
);

char *crisp_engine_get_detail(
    CrispHandle *handle,
    int64_t item_id
);

bool crisp_engine_touch(CrispHandle *handle, int64_t item_id);
bool crisp_engine_toggle_pin(CrispHandle *handle, int64_t item_id);
bool crisp_engine_delete(CrispHandle *handle, int64_t item_id);
size_t crisp_engine_clear_unpinned(CrispHandle *handle);

char *crisp_engine_stats(CrispHandle *handle);
char *crisp_engine_import_maccy(CrispHandle *handle, const char *sqlite_path);

#ifdef __cplusplus
}
#endif

#endif /* CRISP_CORE_H */
