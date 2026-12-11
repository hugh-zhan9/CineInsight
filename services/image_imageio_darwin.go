//go:build darwin

package services

/*
#cgo LDFLAGS: -framework ImageIO -framework CoreFoundation -framework CoreGraphics
#include <CoreFoundation/CoreFoundation.h>
#include <ImageIO/ImageIO.h>
#include <CoreGraphics/CoreGraphics.h>
#include <math.h>
#include <stdlib.h>

static int ci_imageio_convert_jpeg(const char *src_path, const char *dst_path, int max_edge) {
    if (!src_path || !dst_path || max_edge <= 0) {
        return -1;
    }
    CFURLRef src_url = CFURLCreateFromFileSystemRepresentation(
        kCFAllocatorDefault, (const UInt8 *)src_path, strlen(src_path), false);
    if (!src_url) {
        return -2;
    }
    CGImageSourceRef source = CGImageSourceCreateWithURL(src_url, NULL);
    CFRelease(src_url);
    if (!source) {
        return -3;
    }

    CFNumberRef max_size_num = CFNumberCreate(kCFAllocatorDefault, kCFNumberIntType, &max_edge);
    const void *thumb_keys[4] = {
        kCGImageSourceCreateThumbnailFromImageAlways,
        kCGImageSourceCreateThumbnailWithTransform,
        kCGImageSourceShouldCacheImmediately,
        kCGImageSourceThumbnailMaxPixelSize
    };
    const void *thumb_vals[4] = {
        kCFBooleanTrue,
        kCFBooleanTrue,
        kCFBooleanTrue,
        max_size_num
    };
    CFDictionaryRef thumb_opts = CFDictionaryCreate(
        kCFAllocatorDefault, thumb_keys, thumb_vals, 4,
        &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    CFRelease(max_size_num);

    CGImageRef image = CGImageSourceCreateThumbnailAtIndex(source, 0, thumb_opts);
    CFRelease(thumb_opts);
    CFRelease(source);
    if (!image) {
        return -4;
    }

    CFURLRef dst_url = CFURLCreateFromFileSystemRepresentation(
        kCFAllocatorDefault, (const UInt8 *)dst_path, strlen(dst_path), false);
    if (!dst_url) {
        CGImageRelease(image);
        return -5;
    }
    CFStringRef jpeg_uti = CFSTR("public.jpeg");
    CGImageDestinationRef dest = CGImageDestinationCreateWithURL(dst_url, jpeg_uti, 1, NULL);
    CFRelease(dst_url);
    if (!dest) {
        CGImageRelease(image);
        return -6;
    }

    float quality = 0.84f;
    CFNumberRef quality_num = CFNumberCreate(kCFAllocatorDefault, kCFNumberFloatType, &quality);
    const void *dst_keys[1] = { kCGImageDestinationLossyCompressionQuality };
    const void *dst_vals[1] = { quality_num };
    CFDictionaryRef dst_opts = CFDictionaryCreate(
        kCFAllocatorDefault, dst_keys, dst_vals, 1,
        &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    CFRelease(quality_num);

    CGImageDestinationAddImage(dest, image, dst_opts);
    bool ok = CGImageDestinationFinalize(dest);
    CFRelease(dst_opts);
    CFRelease(dest);
    CGImageRelease(image);
    return ok ? 0 : -7;
}

static int ci_imageio_probe_dimensions(const char *src_path, int *out_width, int *out_height) {
    if (!src_path || !out_width || !out_height) {
        return -1;
    }
    CFURLRef src_url = CFURLCreateFromFileSystemRepresentation(
        kCFAllocatorDefault, (const UInt8 *)src_path, strlen(src_path), false);
    if (!src_url) {
        return -2;
    }
    CGImageSourceRef source = CGImageSourceCreateWithURL(src_url, NULL);
    CFRelease(src_url);
    if (!source) {
        return -3;
    }
    CFDictionaryRef props = CGImageSourceCopyPropertiesAtIndex(source, 0, NULL);
    CFRelease(source);
    if (!props) {
        return -4;
    }
    int w = 0, h = 0, orientation = 1;
    CFNumberRef w_ref = (CFNumberRef)CFDictionaryGetValue(props, kCGImagePropertyPixelWidth);
    CFNumberRef h_ref = (CFNumberRef)CFDictionaryGetValue(props, kCGImagePropertyPixelHeight);
    CFNumberRef o_ref = (CFNumberRef)CFDictionaryGetValue(props, kCGImagePropertyOrientation);
    if (w_ref) CFNumberGetValue(w_ref, kCFNumberIntType, &w);
    if (h_ref) CFNumberGetValue(h_ref, kCFNumberIntType, &h);
    if (o_ref) CFNumberGetValue(o_ref, kCFNumberIntType, &orientation);
    CFRelease(props);
    if (w <= 0 || h <= 0) {
        return -5;
    }
    if (orientation >= 5 && orientation <= 8) {
        int tmp = w;
        w = h;
        h = tmp;
    }
    *out_width = w;
    *out_height = h;
    return 0;
}

static CFDictionaryRef ci_imageio_exif_properties(const char *path) {
    CFURLRef url = CFURLCreateFromFileSystemRepresentation(
        kCFAllocatorDefault, (const UInt8 *)path, strlen(path), false);
    if (!url) return NULL;
    CGImageSourceRef source = CGImageSourceCreateWithURL(url, NULL);
    CFRelease(url);
    if (!source) return NULL;
    CFDictionaryRef props = CGImageSourceCopyPropertiesAtIndex(source, 0, NULL);
    CFRelease(source);
    return props;
}

static CFTypeRef ci_imageio_exif_value(CFDictionaryRef dict, CFStringRef key, CFTypeID type) {
    CFTypeRef value = dict ? CFDictionaryGetValue(dict, key) : NULL;
    return value && CFGetTypeID(value) == type ? value : NULL;
}

static CFIndex ci_imageio_exif_string(CFDictionaryRef dict, CFStringRef key, char *out, CFIndex capacity) {
    CFStringRef value = ci_imageio_exif_value(dict, key, CFStringGetTypeID());
    if (!value) return 0;
    CFIndex used = 0;
    CFStringGetBytes(value, CFRangeMake(0, CFStringGetLength(value)), kCFStringEncodingUTF8,
        0, false, (UInt8 *)out, capacity, &used);
    return used;
}

static double ci_imageio_exif_number(CFDictionaryRef dict, CFStringRef key, double missing) {
    CFNumberRef value = ci_imageio_exif_value(dict, key, CFNumberGetTypeID());
    double number;
    return value && CFNumberGetValue(value, kCFNumberDoubleType, &number) && isfinite(number) ? number : missing;
}

static int ci_imageio_exif_iso(CFDictionaryRef dict) {
    CFArrayRef ratings = ci_imageio_exif_value(dict, kCGImagePropertyExifISOSpeedRatings, CFArrayGetTypeID());
    if (!ratings || CFArrayGetCount(ratings) == 0) return 0;
    CFNumberRef value = CFArrayGetValueAtIndex(ratings, 0);
    int iso;
    return CFGetTypeID(value) == CFNumberGetTypeID() &&
        CFNumberGetValue(value, kCFNumberIntType, &iso) && iso > 0 ? iso : 0;
}
*/
import "C"

import (
	"context"
	"fmt"
	"math"
	"strconv"
	"strings"
	"time"
	"unsafe"
)

func nativeFastImageThumbnail(ctx context.Context, sourcePath, destinationPath string, maxEdge int) error {
	if err := ctx.Err(); err != nil {
		return err
	}
	cSrc := C.CString(sourcePath)
	defer C.free(unsafe.Pointer(cSrc))
	cDst := C.CString(destinationPath)
	defer C.free(unsafe.Pointer(cDst))
	if rc := C.ci_imageio_convert_jpeg(cSrc, cDst, C.int(maxEdge)); rc != 0 {
		return fmt.Errorf("imageio thumbnail failed code=%d", int(rc))
	}
	return nil
}

func nativeFastImageProbe(ctx context.Context, sourcePath string) (int, int, error) {
	if err := ctx.Err(); err != nil {
		return 0, 0, err
	}
	cSrc := C.CString(sourcePath)
	defer C.free(unsafe.Pointer(cSrc))
	var w, h C.int
	if rc := C.ci_imageio_probe_dimensions(cSrc, &w, &h); rc != 0 {
		return 0, 0, fmt.Errorf("imageio probe failed code=%d", int(rc))
	}
	return int(w), int(h), nil
}

func nativeFastImageEXIF(path string) (ImageEXIF, bool) {
	cPath := C.CString(path)
	defer C.free(unsafe.Pointer(cPath))
	props := C.ci_imageio_exif_properties(cPath)
	if props == 0 {
		return ImageEXIF{}, false
	}
	defer C.CFRelease(C.CFTypeRef(props))
	dictType := C.CFDictionaryGetTypeID()
	exif := C.CFDictionaryRef(C.ci_imageio_exif_value(props, C.kCGImagePropertyExifDictionary, dictType))
	tiff := C.CFDictionaryRef(C.ci_imageio_exif_value(props, C.kCGImagePropertyTIFFDictionary, dictType))
	gps := C.CFDictionaryRef(C.ci_imageio_exif_value(props, C.kCGImagePropertyGPSDictionary, dictType))
	data := ImageEXIF{
		CameraMake:   imageIOEXIFString(tiff, C.kCGImagePropertyTIFFMake),
		CameraModel:  imageIOEXIFString(tiff, C.kCGImagePropertyTIFFModel),
		LensModel:    imageIOEXIFString(exif, C.kCGImagePropertyExifLensModel),
		ISO:          int(C.ci_imageio_exif_iso(exif)),
		FNumber:      float64(C.ci_imageio_exif_number(exif, C.kCGImagePropertyExifFNumber, 0)),
		ExposureTime: formatExposureTime(float64(C.ci_imageio_exif_number(exif, C.kCGImagePropertyExifExposureTime, 0))),
		FocalLength:  float64(C.ci_imageio_exif_number(exif, C.kCGImagePropertyExifFocalLength, 0)),
	}
	orientation := C.ci_imageio_exif_number(props, C.kCGImagePropertyOrientation, 0)
	if orientation >= 1 && orientation <= 8 {
		data.ExifOrientation = int(orientation)
	}
	for _, key := range []C.CFStringRef{C.kCGImagePropertyExifDateTimeOriginal, C.kCGImagePropertyExifDateTimeDigitized} {
		if taken, err := time.ParseInLocation("2006:01:02 15:04:05", imageIOEXIFString(exif, key), time.Local); err == nil && !taken.IsZero() {
			data.TakenAt = &taken
			break
		}
	}
	latitude := float64(C.ci_imageio_exif_number(gps, C.kCGImagePropertyGPSLatitude, C.double(math.NaN())))
	longitude := float64(C.ci_imageio_exif_number(gps, C.kCGImagePropertyGPSLongitude, C.double(math.NaN())))
	if strings.EqualFold(imageIOEXIFString(gps, C.kCGImagePropertyGPSLatitudeRef), "S") {
		latitude = -math.Abs(latitude)
	}
	if strings.EqualFold(imageIOEXIFString(gps, C.kCGImagePropertyGPSLongitudeRef), "W") {
		longitude = -math.Abs(longitude)
	}
	if validGPSCoordinate(latitude, longitude) {
		data.GPSLatitude, data.GPSLongitude = &latitude, &longitude
	}
	return data, !data.IsEmpty()
}

func imageIOEXIFString(dict C.CFDictionaryRef, key C.CFStringRef) string {
	var buf [4 * imageEXIFTextLimit]C.char
	n := C.ci_imageio_exif_string(dict, key, &buf[0], C.CFIndex(len(buf)))
	return sanitizeImageEXIFText(C.GoStringN(&buf[0], C.int(n)), imageEXIFTextLimit)
}

func formatExposureTime(seconds float64) string {
	if seconds <= 0 {
		return ""
	}
	if reciprocal := 1 / seconds; seconds < 1 && math.Abs(reciprocal-math.Round(reciprocal)) <= reciprocal*1e-7 {
		return truncateRunes(fmt.Sprintf("1/%.0f", reciprocal), imageEXIFExposureLimit)
	}
	return truncateRunes(strconv.FormatFloat(seconds, 'f', -1, 64), imageEXIFExposureLimit)
}
