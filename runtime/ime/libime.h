#ifndef RHUN_LIBIME_H
#define RHUN_LIBIME_H

#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

struct rhun_pinyin;

/* UTF-8 views are valid until the next key, selection, reset, or close.
 * Candidate rows are separated by LF. The selected row uses a page-local index.
 */
struct rhun_pinyin_update {
    const char *preedit;
    size_t preedit_length;
    const char *rows;
    size_t rows_length;
    const char *commit;
    size_t commit_length;
    unsigned int selected;
};

struct rhun_pinyin *rhun_pinyin_open(const char *executable, const char *config);
void rhun_pinyin_close(struct rhun_pinyin *engine);
void rhun_pinyin_reset(struct rhun_pinyin *engine);
/* Key and modifiers are X11 keysym and mask values. Return 1 if consumed. */
int rhun_pinyin_key(struct rhun_pinyin *engine, unsigned int key, unsigned int modifiers);
/* Select a zero-based row on the current page. Return 1 if consumed. */
int rhun_pinyin_select(struct rhun_pinyin *engine, unsigned int row);
void rhun_pinyin_view(const struct rhun_pinyin *engine, struct rhun_pinyin_update *update);

#ifdef __cplusplus
}
#endif
#endif
