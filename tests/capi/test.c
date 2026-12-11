/* SPDX-License-Identifier: LGPL-2.1-or-later WITH OCaml-LGPL-linking-exception */
/* Uses the C interface; the build gives it book.epub on standard input. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <ebook.h>

#define CHECK(x) do { if (!(x)) { fprintf(stderr, "failed: %s (line %d)\n", #x, __LINE__); return 1; } } while (0)

static void count(void *context, const char *id, int is_error, const char *text)
{
    (void)id; (void)is_error; (void)text;
    ++*(size_t *)context;
}

/* ---- a small ZIP (stored entries), made here so no fixture is needed ---- */

typedef struct { const char *name; const char *data; } entry;

static uint32_t crc32_of(const uint8_t *p, size_t n)
{
    uint32_t crc = 0xFFFFFFFFu;
    for (size_t i = 0; i < n; i++) {
        crc ^= p[i];
        for (int k = 0; k < 8; k++) crc = (crc >> 1) ^ (0xEDB88320u & (0u - (crc & 1)));
    }
    return ~crc;
}

static size_t put(uint8_t *out, size_t at, uint32_t value, int bytes)
{
    for (int i = 0; i < bytes; i++) out[at++] = (uint8_t)(value >> (8 * i));
    return at;
}

static size_t make_zip(uint8_t *out, const entry *e, size_t n)
{
    size_t at = 0, offsets[8];
    for (size_t i = 0; i < n; i++) {
        size_t nl = strlen(e[i].name), dl = strlen(e[i].data);
        offsets[i] = at;
        at = put(out, at, 0x04034b50u, 4);
        at = put(out, at, 20, 2); at = put(out, at, 0x800, 2); at = put(out, at, 0, 2);
        at = put(out, at, 0, 2); at = put(out, at, 0x21, 2);
        at = put(out, at, crc32_of((const uint8_t *)e[i].data, dl), 4);
        at = put(out, at, (uint32_t)dl, 4); at = put(out, at, (uint32_t)dl, 4);
        at = put(out, at, (uint32_t)nl, 2); at = put(out, at, 0, 2);
        memcpy(out + at, e[i].name, nl); at += nl;
        memcpy(out + at, e[i].data, dl); at += dl;
    }
    size_t directory = at;
    for (size_t i = 0; i < n; i++) {
        size_t nl = strlen(e[i].name), dl = strlen(e[i].data);
        at = put(out, at, 0x02014b50u, 4);
        at = put(out, at, 20, 2); at = put(out, at, 20, 2); at = put(out, at, 0x800, 2);
        at = put(out, at, 0, 2); at = put(out, at, 0, 2); at = put(out, at, 0x21, 2);
        at = put(out, at, crc32_of((const uint8_t *)e[i].data, dl), 4);
        at = put(out, at, (uint32_t)dl, 4); at = put(out, at, (uint32_t)dl, 4);
        at = put(out, at, (uint32_t)nl, 2);
        at = put(out, at, 0, 2); at = put(out, at, 0, 2); at = put(out, at, 0, 2);
        at = put(out, at, 0, 2); at = put(out, at, 0, 4);
        at = put(out, at, (uint32_t)offsets[i], 4);
        memcpy(out + at, e[i].name, nl); at += nl;
    }
    size_t size = at - directory;
    at = put(out, at, 0x06054b50u, 4);
    at = put(out, at, 0, 2); at = put(out, at, 0, 2);
    at = put(out, at, (uint32_t)n, 2); at = put(out, at, (uint32_t)n, 2);
    at = put(out, at, (uint32_t)size, 4); at = put(out, at, (uint32_t)directory, 4);
    at = put(out, at, 0, 2);
    return at;
}

/* Whether text is UTF-8 with no sequence cut short. */
static int utf8_whole(const char *s)
{
    const unsigned char *p = (const unsigned char *)s;
    while (*p) {
        int more = *p < 0x80 ? 0 : (*p >> 5) == 6 ? 1 : (*p >> 4) == 14 ? 2 : (*p >> 3) == 30 ? 3 : -1;
        if (more < 0) return 0;
        p++;
        for (; more > 0; more--, p++) if ((*p & 0xC0) != 0x80) return 0;
    }
    return 1;
}

static const char ncc[] =
    "<html xmlns='http://www.w3.org/1999/xhtml'><head><title>Test</title>"
    "<meta name='dc:creator' content='A. Author'/><meta name='dc:language' content='en'/>"
    "<meta name='dc:identifier' content='id-1'/></head><body>"
    "<h1 id='h1'><a href='1.smil#t1'>One</a></h1></body></html>";
static const char smil1[] =
    "<smil><body><seq><par id='p1'><text src='ncc.html#h1' id='t1'/>"
    "<audio src='a.mp3' clip-begin='0s' clip-end='2s'/></par></seq></body></smil>";

static int null_handle(void)
{
    uint8_t *data = (uint8_t *)1;
    size_t size = 9, needed = 9;
    ebz_toc_entry e;
    ebz_place place;
    CHECK(strcmp(ebz_format(NULL), "") == 0 && strcmp(ebz_title(NULL), "") == 0);
    CHECK(strcmp(ebz_creator(NULL), "") == 0 && strcmp(ebz_language(NULL), "") == 0);
    CHECK(strcmp(ebz_identifier(NULL), "") == 0);
    CHECK(ebz_resource_count(NULL) == 0 && ebz_resource_path(NULL, 0) == NULL);
    CHECK(ebz_resource_media_type(NULL, 0) == NULL);
    CHECK(ebz_read(NULL, 0, &data, &size) == EBZ_BAD_ARGUMENT && data == NULL && size == 0);
    CHECK(ebz_section_count(NULL) == 0 && ebz_section_document(NULL, 0) == -1);
    CHECK(ebz_section_overlay(NULL, 0) == -1 && ebz_toc_count(NULL) == 0);
    CHECK(ebz_toc_get(NULL, 0, &e) == EBZ_BAD_ARGUMENT);
    data = (uint8_t *)1; size = 9;
    CHECK(ebz_text(NULL, 0, &data, &size) == EBZ_BAD_ARGUMENT && data == NULL && size == 0);
    CHECK(ebz_position_save(NULL, 0, 0, 0, NULL, 0, &needed) == EBZ_BAD_ARGUMENT && needed == 0);
    CHECK(ebz_position_resolve(NULL, "x", &place) == EBZ_BAD_ARGUMENT);
    ebz_free(NULL, 0);
    ebz_close(NULL);
    return 0;
}

static int daisy(void)
{
    static uint8_t zip[1 << 14];
    const entry files[] = { { "ncc.html", ncc }, { "1.smil", smil1 }, { "a.mp3", "ID3" } };
    size_t size = make_zip(zip, files, 3), calls = 0, errors = 9, warnings = 9, bare_errors = 0;
    ebz_publication *p = NULL;
    char message[200];
    uint8_t *data = NULL;
    size_t length = 0;
    ebz_toc_entry e;

    CHECK(ebz_open(zip, size, &p, message, sizeof message) == EBZ_OK && p != NULL);
    CHECK(strcmp(ebz_format(p), "daisy_2_02") == 0);
    CHECK(strcmp(ebz_title(p), "Test") == 0 && strcmp(ebz_creator(p), "A. Author") == 0);
    CHECK(strcmp(ebz_language(p), "en") == 0 && strcmp(ebz_identifier(p), "id-1") == 0);
    CHECK(ebz_resource_count(p) == 3);
    CHECK(ebz_section_count(p) == 1);
    int64_t overlay = ebz_section_overlay(p, 0), document = -1;
    /* The text of an audio book without full text is the NCC, which is no section document. */
    CHECK(ebz_section_document(p, 0) == -1);
    for (size_t i = 0; i < ebz_resource_count(p); i++)
        if (strcmp(ebz_resource_path(p, i), "ncc.html") == 0) document = (int64_t)i;
    CHECK(overlay >= 0 && strcmp(ebz_resource_path(p, (size_t)overlay), "1.smil") == 0);
    CHECK(document >= 0 && document != overlay);
    CHECK(ebz_section_overlay(p, 1) == -1 && ebz_section_document(p, 1) == -1);
    CHECK(strstr(ebz_resource_media_type(p, (size_t)overlay), "smil") != NULL);
    CHECK(ebz_resource_media_type(p, ebz_resource_count(p)) == NULL);
    for (size_t i = 0; i < ebz_resource_count(p); i++) {
        const char *path = ebz_resource_path(p, i), *type = ebz_resource_media_type(p, i);
        CHECK(path != NULL && type != NULL);
        if (strcmp(path, "a.mp3") == 0) CHECK(strcmp(type, "audio/mpeg") == 0);
        CHECK(ebz_read(p, i, &data, &length) == EBZ_OK && length > 0);
        ebz_free(data, length);
    }
    /* Past the end, nothing is returned and nothing is left to free. */
    data = (uint8_t *)1; length = 9;
    CHECK(ebz_read(p, ebz_resource_count(p), &data, &length) == EBZ_NOT_FOUND && data == NULL && length == 0);
    CHECK(ebz_text(p, ebz_resource_count(p), &data, &length) == EBZ_NOT_FOUND && data == NULL && length == 0);
    CHECK(ebz_read(p, 0, NULL, &length) == EBZ_BAD_ARGUMENT && ebz_read(p, 0, &data, NULL) == EBZ_BAD_ARGUMENT);
    CHECK(ebz_toc_count(p) == 1);
    CHECK(ebz_toc_get(p, 0, &e) == EBZ_OK && strcmp(e.label, "One") == 0 && e.resource == overlay);
    CHECK(strcmp(e.fragment, "t1") == 0 && e.depth == 0);
    CHECK(ebz_toc_get(p, 1, &e) == EBZ_NOT_FOUND && ebz_toc_get(p, 0, NULL) == EBZ_BAD_ARGUMENT);
    CHECK(ebz_text(p, (size_t)document, &data, &length) == EBZ_OK && length > 0);
    ebz_free(data, length);
    char saved[512];
    size_t needed = 0;
    CHECK(ebz_position_save(p, (size_t)document, 0, 0, saved, sizeof saved, &needed) == EBZ_OK);
    CHECK(needed == strlen(saved) + 1);
    CHECK(ebz_position_save(p, ebz_resource_count(p), 0, 0, saved, sizeof saved, &needed) == EBZ_NOT_FOUND && needed == 0);
    ebz_place place;
    CHECK(ebz_position_resolve(p, saved, &place) == EBZ_OK && place.resource == (uint32_t)document);
    CHECK(ebz_position_resolve(p, saved, NULL) == EBZ_BAD_ARGUMENT && ebz_position_resolve(p, NULL, &place) == EBZ_BAD_ARGUMENT);
    ebz_close(p);

    /* A real book validated, with and without a callback. */
    CHECK(ebz_validate(zip, size, count, &calls, &errors, &warnings) == EBZ_OK);
    CHECK(calls == errors + warnings);
    size_t bare_warnings = 9;
    CHECK(ebz_validate(zip, size, NULL, NULL, &bare_errors, &bare_warnings) == EBZ_OK);
    CHECK(bare_errors == errors && bare_warnings == warnings);
    CHECK(ebz_validate(NULL, 0, count, &calls, &errors, &warnings) == EBZ_BAD_ARGUMENT);
    return 0;
}

/* The message of a failed open is cut to the buffer, but never in a character. */
static int messages(void)
{
    static uint8_t zip[1 << 12];
    /* Two spellings of a path that leaves the book, one with a multi-byte name. */
    const entry files[] = { { "ncc.html", ncc }, { "\xC3\xA9\xC3\xA9\xC3\xA9/../../\xE2\x82\xAC.smil", "x" } };
    size_t size = make_zip(zip, files, 2);
    ebz_publication *p = NULL;
    char message[200];
    int multibyte = 0;
    for (size_t room = 1; room < sizeof message; room++) {
        memset(message, 'x', sizeof message);
        ebz_status status = ebz_open(zip, size, &p, message, room);
        if (status == EBZ_OK) { ebz_close(p); p = NULL; continue; }
        CHECK(p == NULL && strlen(message) < room && utf8_whole(message));
        if (strchr(message, '\xC3') != NULL || strchr(message, '\xE2') != NULL) multibyte = 1;
    }
    (void)multibyte; /* depends on what the library prints; the loop is the check */
    return 0;
}

int main(void)
{
    static const uint8_t junk[] = "not a book";
    ebz_publication *p = NULL;
    char message[200];
    size_t errors = 0, warnings = 0, calls = 0;

    CHECK(ebz_abi_version() == EBZ_ABI_VERSION);
    CHECK(ebz_open(junk, sizeof junk, &p, message, sizeof message) == EBZ_UNSUPPORTED);
    CHECK(p == NULL && message[0] != '\0');
    CHECK(ebz_open(NULL, 0, &p, NULL, 0) == EBZ_BAD_ARGUMENT);
    CHECK(ebz_open(junk, sizeof junk, NULL, message, sizeof message) == EBZ_BAD_ARGUMENT);
    CHECK(ebz_open(junk, sizeof junk, &p, NULL, 0) == EBZ_UNSUPPORTED && p == NULL);
    CHECK(ebz_validate(junk, sizeof junk, count, &calls, &errors, &warnings) == EBZ_OK);
    CHECK(errors == 1 && calls == 1);
    ebz_close(NULL);
    if (null_handle() != 0 || daisy() != 0 || messages() != 0) return 1;

    static uint8_t book[1 << 20];
    size_t size = fread(book, 1, sizeof book, stdin);
    CHECK(size > 0);
    CHECK(ebz_open(book, size, &p, message, sizeof message) == EBZ_OK);
    printf("%s: %zu resources, %zu sections, %zu contents entries\n",
           ebz_format(p), ebz_resource_count(p), ebz_section_count(p), ebz_toc_count(p));
    CHECK(ebz_section_count(p) > 0);
    CHECK(ebz_creator(p) != NULL && ebz_language(p) != NULL && ebz_identifier(p) != NULL);
    int64_t first = ebz_section_document(p, 0);
    CHECK(first >= 0 && ebz_resource_path(p, (size_t)first) != NULL);
    CHECK(ebz_resource_media_type(p, (size_t)first) != NULL);
    CHECK(strstr(ebz_resource_media_type(p, (size_t)first), "xhtml") != NULL);
    CHECK(ebz_section_overlay(p, 0) == -1); /* an EPUB without a media overlay */
    CHECK(ebz_resource_path(p, ebz_resource_count(p)) == NULL);
    uint8_t *data = NULL;
    size_t length = 0;
    CHECK(ebz_read(p, (size_t)first, &data, &length) == EBZ_OK && length > 0);
    ebz_free(data, length);
    for (size_t i = 0; i < ebz_toc_count(p); i++) {
        ebz_toc_entry e;
        CHECK(ebz_toc_get(p, i, &e) == EBZ_OK && e.label != NULL);
    }
    CHECK(ebz_text(p, (size_t)first, &data, &length) == EBZ_OK && length > 0);
    ebz_free(data, length);
    char saved[1024];
    size_t needed = 0;
    CHECK(ebz_position_save(p, (size_t)first, 1, 0, NULL, 0, &needed) == EBZ_LIMIT);
    CHECK(needed > 1 && needed <= sizeof saved);
    CHECK(ebz_position_save(p, (size_t)first, 1, 0, saved, needed - 1, NULL) == EBZ_LIMIT);
    CHECK(ebz_position_save(p, (size_t)first, 1, 0, saved, needed, NULL) == EBZ_OK);
    ebz_place place;
    CHECK(ebz_position_resolve(p, saved, &place) == EBZ_OK);
    CHECK(place.resource == (uint32_t)first && place.offset == 1 && place.quality == EBZ_EXACT);
    CHECK(ebz_position_resolve(p, "nonsense", &place) == EBZ_INVALID);
    /* The text of the book, validated as a real publication. */
    calls = 0;
    CHECK(ebz_validate(book, size, count, &calls, &errors, &warnings) == EBZ_OK);
    CHECK(calls == errors + warnings);
    ebz_close(p);
    return 0;
}
