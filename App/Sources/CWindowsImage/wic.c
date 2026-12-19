// Windows only: Pilcrow's pictures with the Windows Imaging Component. See CWindowsImage.h.

#define _CRT_SECURE_NO_WARNINGS
#define COBJMACROS
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <objbase.h>
#include <propidl.h>
#include <wincodec.h>
#include <stdlib.h>
#include <string.h>

#include "CWindowsImage.h"

// MARK: COM

typedef struct {
    IWICImagingFactory *factory;
    BOOL uninitialize;
} Wic;

/// COM for the calling thread, as it is if the thread has already started it as a single-threaded apartment,
/// and the imaging factory.
static BOOL wic_open(Wic *wic) {
    wic->factory = NULL;
    HRESULT result = CoInitializeEx(NULL, COINIT_MULTITHREADED);
    // S_OK and S_FALSE are both balanced by CoUninitialize; RPC_E_CHANGED_MODE means COM is already there.
    wic->uninitialize = SUCCEEDED(result);
    if (FAILED(result) && result != RPC_E_CHANGED_MODE) return FALSE;
    result = CoCreateInstance(&CLSID_WICImagingFactory, NULL, CLSCTX_INPROC_SERVER, &IID_IWICImagingFactory,
        (void **)&wic->factory);
    if (FAILED(result)) {
        if (wic->uninitialize) CoUninitialize();
        wic->factory = NULL;
        return FALSE;
    }
    return TRUE;
}

static void wic_close(Wic *wic) {
    if (wic->factory) IWICImagingFactory_Release(wic->factory);
    if (wic->uninitialize) CoUninitialize();
}

#define RELEASE(object) \
    do { \
        if (object) { \
            IUnknown_Release((IUnknown *)(object)); \
            (object) = NULL; \
        } \
    } while (0)

// MARK: Reading

static IWICBitmapDecoder *decoder_from_memory(Wic *wic, const uint8_t *data, size_t length) {
    if (!data || length == 0 || length > MAXDWORD) return NULL;
    IWICStream *stream = NULL;
    IWICBitmapDecoder *decoder = NULL;
    if (SUCCEEDED(IWICImagingFactory_CreateStream(wic->factory, &stream))
        && SUCCEEDED(IWICStream_InitializeFromMemory(stream, (BYTE *)data, (DWORD)length))) {
        // The decoder keeps the stream, and the stream the bytes, which the caller keeps until it is done.
        if (FAILED(IWICImagingFactory_CreateDecoderFromStream(wic->factory, (IStream *)stream, NULL,
                WICDecodeMetadataCacheOnDemand, &decoder)))
            decoder = NULL;
    }
    RELEASE(stream);
    return decoder;
}

/// The frame's EXIF orientation, 1 to 8; 1 if it has none.
static int frame_orientation(IWICBitmapFrameDecode *frame) {
    static const WCHAR *const paths[] = {L"/app1/ifd/{ushort=274}", L"/ifd/{ushort=274}"};
    IWICMetadataQueryReader *reader = NULL;
    if (FAILED(IWICBitmapFrameDecode_GetMetadataQueryReader(frame, &reader))) return 1;
    int orientation = 1;
    for (size_t i = 0; i < sizeof paths / sizeof paths[0]; i++) {
        PROPVARIANT value;
        PropVariantInit(&value);
        if (SUCCEEDED(IWICMetadataQueryReader_GetMetadataByName(reader, paths[i], &value)) && value.vt == VT_UI2
            && value.uiVal >= 1 && value.uiVal <= 8)
            orientation = value.uiVal;
        PropVariantClear(&value);
        if (orientation != 1) break;
    }
    RELEASE(reader);
    return orientation;
}

static BOOL turns_sideways(int orientation) { return orientation >= 5 && orientation <= 8; }

/// The first frame of a decoder, its size as drawn, and its orientation.
static IWICBitmapFrameDecode *first_frame(IWICBitmapDecoder *decoder, UINT *width, UINT *height, int *orientation) {
    IWICBitmapFrameDecode *frame = NULL;
    if (FAILED(IWICBitmapDecoder_GetFrame(decoder, 0, &frame))) return NULL;
    UINT w = 0, h = 0;
    if (FAILED(IWICBitmapFrameDecode_GetSize(frame, &w, &h)) || w == 0 || h == 0) {
        RELEASE(frame);
        return NULL;
    }
    *orientation = frame_orientation(frame);
    *width = turns_sideways(*orientation) ? h : w;
    *height = turns_sideways(*orientation) ? w : h;
    return frame;
}

static int decoder_size(IWICBitmapDecoder *decoder, int32_t *width, int32_t *height) {
    UINT w, h;
    int orientation;
    IWICBitmapFrameDecode *frame = first_frame(decoder, &w, &h, &orientation);
    if (!frame) return 0;
    RELEASE(frame);
    if (w > INT32_MAX || h > INT32_MAX) return 0;
    *width = (int32_t)w;
    *height = (int32_t)h;
    return 1;
}

int pilcrow_image_size(const uint8_t *data, size_t length, int32_t *width, int32_t *height) {
    Wic wic;
    if (!wic_open(&wic)) return 0;
    IWICBitmapDecoder *decoder = decoder_from_memory(&wic, data, length);
    int ok = decoder && decoder_size(decoder, width, height);
    RELEASE(decoder);
    wic_close(&wic);
    return ok;
}

int pilcrow_image_file_size(const char *utf8_path, int32_t *width, int32_t *height) {
    int count = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, utf8_path, -1, NULL, 0);
    if (count <= 0) return 0;
    WCHAR *path = malloc((size_t)count * sizeof(WCHAR));
    if (!path) return 0;
    MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, utf8_path, -1, path, count);
    Wic wic;
    int ok = 0;
    if (wic_open(&wic)) {
        IWICBitmapDecoder *decoder = NULL;
        if (SUCCEEDED(IWICImagingFactory_CreateDecoderFromFilename(wic.factory, path, NULL, GENERIC_READ,
                WICDecodeMetadataCacheOnDemand, &decoder)))
            ok = decoder_size(decoder, width, height);
        RELEASE(decoder);
        wic_close(&wic);
    }
    free(path);
    return ok;
}

int pilcrow_image_extension(const uint8_t *data, size_t length, char out[16]) {
    static const struct {
        const GUID *container;
        const char *extension;
    } formats[] = {
        {&GUID_ContainerFormatPng, "png"}, {&GUID_ContainerFormatJpeg, "jpg"}, {&GUID_ContainerFormatGif, "gif"},
        {&GUID_ContainerFormatTiff, "tiff"}, {&GUID_ContainerFormatBmp, "bmp"}, {&GUID_ContainerFormatIco, "ico"},
        {&GUID_ContainerFormatWmp, "jxr"}, {&GUID_ContainerFormatHeif, "heic"}, {&GUID_ContainerFormatWebp, "webp"},
    };
    Wic wic;
    if (!wic_open(&wic)) return 0;
    int ok = 0;
    IWICBitmapDecoder *decoder = decoder_from_memory(&wic, data, length);
    GUID container;
    if (decoder && SUCCEEDED(IWICBitmapDecoder_GetContainerFormat(decoder, &container))) {
        for (size_t i = 0; i < sizeof formats / sizeof formats[0]; i++) {
            if (IsEqualGUID(&container, formats[i].container)) {
                strcpy(out, formats[i].extension);
                ok = 1;
                break;
            }
        }
    }
    RELEASE(decoder);
    wic_close(&wic);
    return ok;
}

// MARK: Writing

/// The bytes of a memory stream that CreateStreamOnHGlobal made.
static int stream_bytes(IStream *stream, PilcrowImageBytes *out) {
    STATSTG stat;
    HGLOBAL global = NULL;
    if (FAILED(IStream_Stat(stream, &stat, STATFLAG_NONAME)) || stat.cbSize.QuadPart == 0
        || stat.cbSize.QuadPart > SIZE_MAX || FAILED(GetHGlobalFromStream(stream, &global)))
        return 0;
    const void *source = GlobalLock(global);
    if (!source) return 0;
    size_t length = (size_t)stat.cbSize.QuadPart;
    uint8_t *copy = malloc(length);
    if (copy) memcpy(copy, source, length);
    GlobalUnlock(global);
    if (!copy) return 0;
    out->bytes = copy;
    out->length = length;
    return 1;
}

/// A picture as 32-bit BGRA, in a container format (PNG or TIFF): its pixels, size and resolution.
static int encode(Wic *wic, const GUID *container, IWICBitmapSource *source, UINT width, UINT height, double dpi_x,
    double dpi_y, PilcrowImageBytes *out) {
    IStream *memory = NULL;
    IWICBitmapEncoder *encoder = NULL;
    IWICBitmapFrameEncode *frame = NULL;
    int ok = 0;
    WICPixelFormatGUID format = GUID_WICPixelFormat32bppBGRA;
    if (FAILED(CreateStreamOnHGlobal(NULL, TRUE, &memory))
        || FAILED(IWICImagingFactory_CreateEncoder(wic->factory, container, NULL, &encoder))
        || FAILED(IWICBitmapEncoder_Initialize(encoder, memory, WICBitmapEncoderNoCache))
        || FAILED(IWICBitmapEncoder_CreateNewFrame(encoder, &frame, NULL))
        || FAILED(IWICBitmapFrameEncode_Initialize(frame, NULL))
        || FAILED(IWICBitmapFrameEncode_SetSize(frame, width, height))
        || FAILED(IWICBitmapFrameEncode_SetPixelFormat(frame, &format))
        || !IsEqualGUID(&format, &GUID_WICPixelFormat32bppBGRA))
        goto done;
    if (dpi_x > 0 && dpi_y > 0) IWICBitmapFrameEncode_SetResolution(frame, dpi_x, dpi_y);
    if (FAILED(IWICBitmapFrameEncode_WriteSource(frame, source, NULL)) || FAILED(IWICBitmapFrameEncode_Commit(frame))
        || FAILED(IWICBitmapEncoder_Commit(encoder)))
        goto done;
    ok = stream_bytes(memory, out);
done:
    RELEASE(frame);
    RELEASE(encoder);
    RELEASE(memory);
    return ok;
}

/// The orientation's flips and turns: EXIF's 2 to 8 as WIC applies them (a turn first, then a flip).
static BOOL orientation_transform(int orientation, WICBitmapTransformOptions *transform) {
    switch (orientation) {
    case 2: *transform = WICBitmapTransformFlipHorizontal; return TRUE;
    case 3: *transform = WICBitmapTransformRotate180; return TRUE;
    case 4: *transform = WICBitmapTransformFlipVertical; return TRUE;
    case 5: *transform = WICBitmapTransformRotate270 | WICBitmapTransformFlipHorizontal; return TRUE;
    case 6: *transform = WICBitmapTransformRotate90; return TRUE;
    case 7: *transform = WICBitmapTransformRotate90 | WICBitmapTransformFlipHorizontal; return TRUE;
    case 8: *transform = WICBitmapTransformRotate270; return TRUE;
    default: return FALSE;
    }
}

int pilcrow_image_png(const uint8_t *data, size_t length, PilcrowImageBytes *out) {
    Wic wic;
    if (!wic_open(&wic)) return 0;
    IWICBitmapDecoder *decoder = decoder_from_memory(&wic, data, length);
    IWICBitmapFrameDecode *frame = NULL;
    IWICFormatConverter *converter = NULL;
    IWICBitmapFlipRotator *rotator = NULL;
    int ok = 0;
    UINT width = 0, height = 0;
    int orientation = 1;
    double dpi_x = 0, dpi_y = 0;
    IWICBitmapSource *source;
    WICBitmapTransformOptions transform;
    if (decoder) frame = first_frame(decoder, &width, &height, &orientation);
    if (!frame) goto done;
    if (FAILED(IWICBitmapFrameDecode_GetResolution(frame, &dpi_x, &dpi_y))) dpi_x = dpi_y = 0;
    if (turns_sideways(orientation)) {
        double swap = dpi_x;
        dpi_x = dpi_y;
        dpi_y = swap;
    }
    if (FAILED(IWICImagingFactory_CreateFormatConverter(wic.factory, &converter))
        || FAILED(IWICFormatConverter_Initialize(converter, (IWICBitmapSource *)frame, &GUID_WICPixelFormat32bppBGRA,
            WICBitmapDitherTypeNone, NULL, 0.0, WICBitmapPaletteTypeCustom)))
        goto done;
    source = (IWICBitmapSource *)converter;
    if (orientation_transform(orientation, &transform)) {
        if (FAILED(IWICImagingFactory_CreateBitmapFlipRotator(wic.factory, &rotator))
            || FAILED(IWICBitmapFlipRotator_Initialize(rotator, source, transform)))
            goto done;
        source = (IWICBitmapSource *)rotator;
    }
    ok = encode(&wic, &GUID_ContainerFormatPng, source, width, height, dpi_x, dpi_y, out);
done:
    RELEASE(rotator);
    RELEASE(converter);
    RELEASE(frame);
    RELEASE(decoder);
    wic_close(&wic);
    return ok;
}

int pilcrow_image_solid_tiff(int32_t width, int32_t height, uint32_t argb, PilcrowImageBytes *out) {
    if (width <= 0 || height <= 0 || (uint64_t)width * (uint64_t)height > (1u << 24)) return 0;
    size_t count = (size_t)width * (size_t)height;
    uint32_t *pixels = malloc(count * sizeof(uint32_t));
    if (!pixels) return 0;
    for (size_t i = 0; i < count; i++) pixels[i] = argb;
    Wic wic;
    int ok = 0;
    if (wic_open(&wic)) {
        IWICBitmap *bitmap = NULL;
        if (SUCCEEDED(IWICImagingFactory_CreateBitmapFromMemory(wic.factory, (UINT)width, (UINT)height,
                &GUID_WICPixelFormat32bppBGRA, (UINT)width * 4, (UINT)(count * 4), (BYTE *)pixels, &bitmap)))
            ok = encode(&wic, &GUID_ContainerFormatTiff, (IWICBitmapSource *)bitmap, (UINT)width, (UINT)height, 0, 0, out);
        RELEASE(bitmap);
        wic_close(&wic);
    }
    free(pixels);
    return ok;
}

void pilcrow_image_free(PilcrowImageBytes bytes) { free(bytes.bytes); }
