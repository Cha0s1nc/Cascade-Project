// Works around a crash in Flutter's Linux engine (seen in 3.44.1,
// fl_compositor_opengl.cc). On X11, GTK and Flutter cannot share textures, so
// the engine reads each frame into memory (glReadPixels) and GTK's draw uploads
// it again (glTexImage2D). When the window grows and no new frame comes in
// time ("Timed out waiting for OpenGL frame"), it uploads the old, smaller
// frame at the window's new size and reads past its end: garbage on screen, or
// a segfault, most often at launch, when the window takes its saved size.
//
// The engine calls both through libepoxy's function pointers, which anyone may
// set. These wrappers note the size of the frame last read, and when that same
// memory is uploaded at another size, upload a copy of the right size instead,
// see-through where the old frame ends. Every other call passes straight on.
//
// ponytail: goes away once the engine checks the size itself.
#include "frame_guard.h"

#include <epoxy/gl.h>
#include <glib.h>

#include <cstring>
#include <mutex>

namespace {

// One of epoxy's function pointers with a wrapper in it. The pointer starts at
// a stub that, on its first call, looks the real function up, puts it in the
// pointer and calls through the pointer: with the wrapper there, a loop. So the
// first call gets the stub back in place, and the wrapper goes in after it.
template <typename F>
struct Wrapped {
  F* pointer;
  F wrapper;
  F real = nullptr;
  bool found = false;
  std::mutex mutex;

  void install() {
    real = *pointer;
    *pointer = wrapper;
  }

  template <typename... Args>
  void call(Args... args) {
    {
      std::lock_guard<std::mutex> lock(mutex);
      if (!found) {
        *pointer = real;
        real(args...);
        real = *pointer;
        *pointer = wrapper;
        found = true;
        return;
      }
    }
    real(args...);
  }
};

void GLAPIENTRY guarded_read_pixels(GLint x, GLint y, GLsizei width, GLsizei height, GLenum format,
                                    GLenum type, void* pixels);
void GLAPIENTRY guarded_tex_image(GLenum target, GLint level, GLint internal_format, GLsizei width,
                                  GLsizei height, GLint border, GLenum format, GLenum type,
                                  const void* pixels);

Wrapped<PFNGLREADPIXELSPROC> read_pixels{&epoxy_glReadPixels, guarded_read_pixels};
Wrapped<PFNGLTEXIMAGE2DPROC> tex_image{&epoxy_glTexImage2D, guarded_tex_image};

// The frame last read. Frames are read on Flutter's raster thread and uploaded
// on the main one. The engine's own lock keeps the memory still meanwhile; this
// one is for these.
std::mutex frame_mutex;
const void* frame_pixels = nullptr;
GLsizei frame_width = 0;
GLsizei frame_height = 0;

void GLAPIENTRY guarded_read_pixels(GLint x, GLint y, GLsizei width, GLsizei height, GLenum format,
                                    GLenum type, void* pixels) {
  read_pixels.call(x, y, width, height, format, type, pixels);
  if (format != GL_RGBA || type != GL_UNSIGNED_BYTE || pixels == nullptr) return;
  std::lock_guard<std::mutex> lock(frame_mutex);
  frame_pixels = pixels;
  frame_width = width;
  frame_height = height;
}

void GLAPIENTRY guarded_tex_image(GLenum target, GLint level, GLint internal_format, GLsizei width,
                                  GLsizei height, GLint border, GLenum format, GLenum type,
                                  const void* pixels) {
  GLsizei have_width = 0, have_height = 0;
  if (pixels != nullptr && format == GL_RGBA && type == GL_UNSIGNED_BYTE) {
    std::lock_guard<std::mutex> lock(frame_mutex);
    if (pixels == frame_pixels) {
      have_width = frame_width;
      have_height = frame_height;
    }
  }
  if (have_width == 0 || (have_width == width && have_height == height)) {
    tex_image.call(target, level, internal_format, width, height, border, format, type, pixels);
    return;
  }
  g_debug("frame guard: a %dx%d frame for a %dx%d window", have_width, have_height, width, height);
  g_autofree guint8* fitted = static_cast<guint8*>(g_malloc0_n(static_cast<gsize>(width) * height, 4));
  const gsize row = static_cast<gsize>(MIN(width, have_width)) * 4;
  for (GLsizei y = 0; y < MIN(height, have_height); y++) {
    memcpy(fitted + static_cast<gsize>(y) * width * 4,
           static_cast<const guint8*>(pixels) + static_cast<gsize>(y) * have_width * 4, row);
  }
  tex_image.call(target, level, internal_format, width, height, border, format, type,
                 static_cast<const void*>(fitted));
}

}  // namespace

void install_frame_guard() {
  read_pixels.install();
  tex_image.install();
}
