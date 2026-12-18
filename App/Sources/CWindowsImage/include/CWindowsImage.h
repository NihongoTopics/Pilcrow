// Windows only: what ImageIO does for Pilcrow on the Mac and gdk-pixbuf on Linux, with the Windows
// Imaging Component (WIC). The Swift side is AnkiCore's WindowsImage.

#ifndef CWINDOWSIMAGE_H
#define CWINDOWSIMAGE_H

#include <stddef.h>
#include <stdint.h>

/// Bytes owned by this library. Free with pilcrow_image_free.
typedef struct {
    uint8_t *bytes;
    size_t length;
} PilcrowImageBytes;

/// Each function returns 1 on success and 0 when WIC can't read or write the picture.

/// The picture's first frame as a PNG, turned as its EXIF orientation says (the PNG has no orientation).
int pilcrow_image_png(const uint8_t *data, size_t length, PilcrowImageBytes *out);

/// The first frame's width and height as drawn (turned by its orientation).
int pilcrow_image_size(const uint8_t *data, size_t length, int32_t *width, int32_t *height);

/// The same for a file, named in UTF-8, read where WIC can without loading all of it.
int pilcrow_image_file_size(const char *utf8_path, int32_t *width, int32_t *height);

/// A file extension for the bytes' picture format ("png", "jpg", "gif", "tiff", "bmp", ...), in out (NUL-terminated).
int pilcrow_image_extension(const uint8_t *data, size_t length, char out[16]);

/// A picture of one colour (0xAARRGGBB), as TIFF, for checking what is pasted in.
int pilcrow_image_solid_tiff(int32_t width, int32_t height, uint32_t argb, PilcrowImageBytes *out);

void pilcrow_image_free(PilcrowImageBytes bytes);

#endif
