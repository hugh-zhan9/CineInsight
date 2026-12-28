//! GPU video surface for Iced 0.14 (`iced::widget::shader::Primitive` backed by `iced::wgpu`
//! reusable `Rgba8UnormSrgb` texture) + automatic `tiny-skia` software fallback (`image::Handle`).

use std::borrow::Cow;
use std::marker::PhantomData;
use std::sync::Arc;

use iced::wgpu;
use iced::widget::shader::{self, Shader, Viewport};
use iced::widget::{container, image};
use iced::{mouse, Background, Color, ContentFit, Element, Length, Rectangle};

use crate::engine::{FrameBuffer, FrameSwapSlot};

/// Abstract frame producer consumed by [`VideoSurfaceProgram`] and the software fallback widget.
pub trait VideoFrameSource: Send + Sync + std::fmt::Debug {
    fn source_id(&self) -> u64;
    fn latest_frame(&self) -> Option<Arc<FrameBuffer>>;
    fn frame_generation(&self) -> u64;
    fn set_viewport_size(&self, width: u32, height: u32);
}

impl VideoFrameSource for FrameSwapSlot {
    fn source_id(&self) -> u64 {
        FrameSwapSlot::source_id(self)
    }

    fn latest_frame(&self) -> Option<Arc<FrameBuffer>> {
        FrameSwapSlot::latest_frame(self)
    }

    fn frame_generation(&self) -> u64 {
        FrameSwapSlot::generation(self)
    }

    fn set_viewport_size(&self, width: u32, height: u32) {
        FrameSwapSlot::set_viewport_size(self, width, height);
    }
}

/// Computes aspect-preserving `(scale_x, scale_y)` factors in `(0.0..=1.0]` for letterboxing /
/// pillarboxing a `frame_w x frame_h` image inside a `viewport_w x viewport_h` rectangle.
///
/// The shader maps viewport UV `[0, 1]` via `((uv - 0.5) / scale) + 0.5`; coordinates outside
/// `[0, 1]` render pure black bars.
pub fn compute_aspect_scale(
    frame_w: u32,
    frame_h: u32,
    viewport_w: f32,
    viewport_h: f32,
) -> (f32, f32) {
    if frame_w == 0 || frame_h == 0 || viewport_w <= 0.0 || viewport_h <= 0.0 {
        return (1.0, 1.0);
    }
    let frame_aspect = frame_w as f32 / frame_h as f32;
    let view_aspect = viewport_w / viewport_h;
    if !frame_aspect.is_finite() || !view_aspect.is_finite() || frame_aspect <= 0.0 || view_aspect <= 0.0 {
        return (1.0, 1.0);
    }
    if frame_aspect > view_aspect {
        // Video is wider than viewport -> letterbox (top/bottom black bars)
        (1.0, (view_aspect / frame_aspect).clamp(0.01, 1.0))
    } else {
        // Video is taller than viewport -> pillarbox (left/right black bars)
        ((frame_aspect / view_aspect).clamp(0.01, 1.0), 1.0)
    }
}

/// Converts `libmpv` `rgb0` pixels (where byte 3 is undefined padding per `render.h`) into
/// strictly opaque RGBA (`a = 0xFF`) for `tiny-skia` software rendering.
pub fn rgb0_to_rgba_opaque(rgb0: &[u8]) -> Vec<u8> {
    let mut out = rgb0.to_vec();
    for px in out.chunks_exact_mut(4) {
        px[3] = 0xFF;
    }
    out
}

/// Returns `true` when `ICED_BACKEND` explicitly selects CPU software rendering (`tiny-skia`).
pub fn is_software_renderer_active() -> bool {
    std::env::var("ICED_BACKEND")
        .map(|v| {
            let low = v.trim().to_ascii_lowercase();
            low == "tiny-skia" || low == "tiny_skia" || low == "software"
        })
        .unwrap_or(false)
}

/// Renders the embedded video surface using `iced::widget::shader::Shader` (`wgpu`) by default,
/// or falls back seamlessly to `iced::widget::image::Handle::from_rgba` when under `tiny-skia`.
pub fn video_surface_view<'a, M: 'a>(
    source: Arc<dyn VideoFrameSource>,
    force_software_fallback: bool,
) -> Element<'a, M> {
    if force_software_fallback || is_software_renderer_active() {
        if let Some(frame) = source.latest_frame() {
            if frame.width > 0 && frame.height > 0 && frame.pixels.len() >= (frame.width as usize * frame.height as usize * 4) {
                let rgba = rgb0_to_rgba_opaque(&frame.pixels);
                let handle = image::Handle::from_rgba(frame.width, frame.height, rgba);
                return container(
                    image(handle)
                        .width(Length::Fill)
                        .height(Length::Fill)
                        .content_fit(ContentFit::Contain),
                )
                .width(Length::Fill)
                .height(Length::Fill)
                .style(|_| container::Style {
                    background: Some(Background::Color(Color::BLACK)),
                    ..Default::default()
                })
                .into();
            }
        }
        return container(iced::widget::space::horizontal())
            .width(Length::Fill)
            .height(Length::Fill)
            .style(|_| container::Style {
                background: Some(Background::Color(Color::BLACK)),
                ..Default::default()
            })
            .into();
    }

    Shader::new(VideoSurfaceProgram::new(source))
        .width(Length::Fill)
        .height(Length::Fill)
        .into()
}

/// Iced 0.14 [`shader::Program`] binding a [`VideoFrameSource`] to [`VideoPrimitive`].
#[derive(Debug)]
pub struct VideoSurfaceProgram<M> {
    source: Arc<dyn VideoFrameSource>,
    _marker: PhantomData<M>,
}

impl<M> VideoSurfaceProgram<M> {
    pub fn new(source: Arc<dyn VideoFrameSource>) -> Self {
        Self {
            source,
            _marker: PhantomData,
        }
    }
}

impl<M> shader::Program<M> for VideoSurfaceProgram<M> {
    type State = ();
    type Primitive = VideoPrimitive;

    fn draw(
        &self,
        _state: &Self::State,
        _cursor: mouse::Cursor,
        _bounds: Rectangle,
    ) -> Self::Primitive {
        VideoPrimitive {
            source: self.source.clone(),
        }
    }
}

/// Custom `wgpu` primitive uploading decoded `rgb0` video frames only when `(source_id, generation)`
/// advances and drawing directly inside Iced's active `RenderPass` (`draw` returns `true`).
#[derive(Debug)]
pub struct VideoPrimitive {
    source: Arc<dyn VideoFrameSource>,
}

#[repr(C)]
#[derive(Debug, Clone, Copy)]
struct VideoUniforms {
    scale_x: f32,
    scale_y: f32,
    has_frame: f32,
    _pad: f32,
}

impl VideoUniforms {
    fn to_bytes(self) -> [u8; 16] {
        let mut out = [0u8; 16];
        out[0..4].copy_from_slice(&self.scale_x.to_ne_bytes());
        out[4..8].copy_from_slice(&self.scale_y.to_ne_bytes());
        out[8..12].copy_from_slice(&self.has_frame.to_ne_bytes());
        out[12..16].copy_from_slice(&self._pad.to_ne_bytes());
        out
    }
}

const VIDEO_QUAD_WGSL: &str = r#"
struct VideoUniforms {
    scale_x: f32,
    scale_y: f32,
    has_frame: f32,
    _pad: f32,
};

@group(0) @binding(0) var video_tex: texture_2d<f32>;
@group(0) @binding(1) var video_sampler: sampler;
@group(0) @binding(2) var<uniform> uniforms: VideoUniforms;

struct VsOut {
    @builtin(position) pos: vec4<f32>,
    @location(0) uv: vec2<f32>,
};

@vertex
fn vs_main(@builtin(vertex_index) idx: u32) -> VsOut {
    // Fullscreen triangle covering NDC [-1, 1] with UV [0, 1] (top-left origin).
    var positions = array<vec2<f32>, 3>(
        vec2<f32>(-1.0, -1.0),
        vec2<f32>(3.0, -1.0),
        vec2<f32>(-1.0, 3.0),
    );
    var uvs = array<vec2<f32>, 3>(
        vec2<f32>(0.0, 1.0),
        vec2<f32>(2.0, 1.0),
        vec2<f32>(0.0, -1.0),
    );
    var out: VsOut;
    out.pos = vec4<f32>(positions[idx], 0.0, 1.0);
    out.uv = uvs[idx];
    return out;
}

@fragment
fn fs_main(in: VsOut) -> @location(0) vec4<f32> {
    if uniforms.has_frame < 0.5 {
        return vec4<f32>(0.0, 0.0, 0.0, 1.0);
    }
    let mapped = (in.uv - vec2<f32>(0.5, 0.5)) / vec2<f32>(uniforms.scale_x, uniforms.scale_y)
        + vec2<f32>(0.5, 0.5);
    if mapped.x < 0.0 || mapped.x > 1.0 || mapped.y < 0.0 || mapped.y > 1.0 {
        return vec4<f32>(0.0, 0.0, 0.0, 1.0);
    }
    let sample = textureSample(video_tex, video_sampler, mapped);
    // Force opaque alpha = 1.0 because `libmpv` `rgb0` byte 3 is undefined padding.
    return vec4<f32>(sample.rgb, 1.0);
}
"#;

pub struct VideoPipeline {
    render_pipeline: wgpu::RenderPipeline,
    bind_group_layout: wgpu::BindGroupLayout,
    sampler: wgpu::Sampler,
    uniform_buffer: wgpu::Buffer,
    texture: wgpu::Texture,
    bind_group: wgpu::BindGroup,
    tex_width: u32,
    tex_height: u32,
    uploaded_source_id: u64,
    uploaded_gen: u64,
}

impl VideoPipeline {
    fn create_texture_and_bind_group(
        device: &wgpu::Device,
        layout: &wgpu::BindGroupLayout,
        sampler: &wgpu::Sampler,
        uniform_buffer: &wgpu::Buffer,
        width: u32,
        height: u32,
    ) -> (wgpu::Texture, wgpu::BindGroup) {
        let texture = device.create_texture(&wgpu::TextureDescriptor {
            label: Some("cineinsight_video_frame_tex"),
            size: wgpu::Extent3d {
                width: width.max(1),
                height: height.max(1),
                depth_or_array_layers: 1,
            },
            mip_level_count: 1,
            sample_count: 1,
            dimension: wgpu::TextureDimension::D2,
            format: wgpu::TextureFormat::Rgba8UnormSrgb,
            usage: wgpu::TextureUsages::TEXTURE_BINDING | wgpu::TextureUsages::COPY_DST,
            view_formats: &[],
        });
        let view = texture.create_view(&wgpu::TextureViewDescriptor::default());
        let bind_group = device.create_bind_group(&wgpu::BindGroupDescriptor {
            label: Some("cineinsight_video_bind_group"),
            layout,
            entries: &[
                wgpu::BindGroupEntry {
                    binding: 0,
                    resource: wgpu::BindingResource::TextureView(&view),
                },
                wgpu::BindGroupEntry {
                    binding: 1,
                    resource: wgpu::BindingResource::Sampler(sampler),
                },
                wgpu::BindGroupEntry {
                    binding: 2,
                    resource: uniform_buffer.as_entire_binding(),
                },
            ],
        });
        (texture, bind_group)
    }
}

impl shader::Pipeline for VideoPipeline {
    fn new(device: &wgpu::Device, queue: &wgpu::Queue, format: wgpu::TextureFormat) -> Self {
        let shader = device.create_shader_module(wgpu::ShaderModuleDescriptor {
            label: Some("cineinsight_video_quad_shader"),
            source: wgpu::ShaderSource::Wgsl(Cow::Borrowed(VIDEO_QUAD_WGSL)),
        });

        let bind_group_layout = device.create_bind_group_layout(&wgpu::BindGroupLayoutDescriptor {
            label: Some("cineinsight_video_bgl"),
            entries: &[
                wgpu::BindGroupLayoutEntry {
                    binding: 0,
                    visibility: wgpu::ShaderStages::FRAGMENT,
                    ty: wgpu::BindingType::Texture {
                        sample_type: wgpu::TextureSampleType::Float { filterable: true },
                        view_dimension: wgpu::TextureViewDimension::D2,
                        multisampled: false,
                    },
                    count: None,
                },
                wgpu::BindGroupLayoutEntry {
                    binding: 1,
                    visibility: wgpu::ShaderStages::FRAGMENT,
                    ty: wgpu::BindingType::Sampler(wgpu::SamplerBindingType::Filtering),
                    count: None,
                },
                wgpu::BindGroupLayoutEntry {
                    binding: 2,
                    visibility: wgpu::ShaderStages::FRAGMENT,
                    ty: wgpu::BindingType::Buffer {
                        ty: wgpu::BufferBindingType::Uniform,
                        has_dynamic_offset: false,
                        min_binding_size: None,
                    },
                    count: None,
                },
            ],
        });

        let pipeline_layout = device.create_pipeline_layout(&wgpu::PipelineLayoutDescriptor {
            label: Some("cineinsight_video_pipeline_layout"),
            bind_group_layouts: &[&bind_group_layout],
            push_constant_ranges: &[],
        });

        let render_pipeline = device.create_render_pipeline(&wgpu::RenderPipelineDescriptor {
            label: Some("cineinsight_video_render_pipeline"),
            layout: Some(&pipeline_layout),
            vertex: wgpu::VertexState {
                module: &shader,
                entry_point: Some("vs_main"),
                compilation_options: wgpu::PipelineCompilationOptions::default(),
                buffers: &[],
            },
            primitive: wgpu::PrimitiveState {
                topology: wgpu::PrimitiveTopology::TriangleList,
                ..Default::default()
            },
            depth_stencil: None,
            multisample: wgpu::MultisampleState::default(),
            fragment: Some(wgpu::FragmentState {
                module: &shader,
                entry_point: Some("fs_main"),
                compilation_options: wgpu::PipelineCompilationOptions::default(),
                targets: &[Some(wgpu::ColorTargetState {
                    format,
                    blend: None,
                    write_mask: wgpu::ColorWrites::ALL,
                })],
            }),
            multiview: None,
            cache: None,
        });

        let sampler = device.create_sampler(&wgpu::SamplerDescriptor {
            label: Some("cineinsight_video_sampler"),
            address_mode_u: wgpu::AddressMode::ClampToEdge,
            address_mode_v: wgpu::AddressMode::ClampToEdge,
            address_mode_w: wgpu::AddressMode::ClampToEdge,
            mag_filter: wgpu::FilterMode::Linear,
            min_filter: wgpu::FilterMode::Linear,
            mipmap_filter: wgpu::FilterMode::Nearest,
            ..Default::default()
        });

        let uniform_buffer = device.create_buffer(&wgpu::BufferDescriptor {
            label: Some("cineinsight_video_uniforms"),
            size: 16,
            usage: wgpu::BufferUsages::UNIFORM | wgpu::BufferUsages::COPY_DST,
            mapped_at_creation: false,
        });
        let init_uniforms = VideoUniforms {
            scale_x: 1.0,
            scale_y: 1.0,
            has_frame: 0.0,
            _pad: 0.0,
        };
        queue.write_buffer(&uniform_buffer, 0, &init_uniforms.to_bytes());

        let (texture, bind_group) = Self::create_texture_and_bind_group(
            device,
            &bind_group_layout,
            &sampler,
            &uniform_buffer,
            1,
            1,
        );
        // Seed initial 1x1 black pixel so texture is defined before first video frame arrives.
        queue.write_texture(
            wgpu::TexelCopyTextureInfo {
                texture: &texture,
                mip_level: 0,
                origin: wgpu::Origin3d::ZERO,
                aspect: wgpu::TextureAspect::All,
            },
            &[0, 0, 0, 255],
            wgpu::TexelCopyBufferLayout {
                offset: 0,
                bytes_per_row: Some(4),
                rows_per_image: Some(1),
            },
            wgpu::Extent3d {
                width: 1,
                height: 1,
                depth_or_array_layers: 1,
            },
        );

        Self {
            render_pipeline,
            bind_group_layout,
            sampler,
            uniform_buffer,
            texture,
            bind_group,
            tex_width: 1,
            tex_height: 1,
            uploaded_source_id: 0,
            uploaded_gen: 0,
        }
    }
}

impl shader::Primitive for VideoPrimitive {
    type Pipeline = VideoPipeline;

    fn prepare(
        &self,
        pipeline: &mut Self::Pipeline,
        device: &wgpu::Device,
        queue: &wgpu::Queue,
        bounds: &Rectangle,
        viewport: &Viewport,
    ) {
        let scale = viewport.scale_factor();
        let phys_w = (bounds.width * scale).round().max(1.0) as u32;
        let phys_h = (bounds.height * scale).round().max(1.0) as u32;
        self.source.set_viewport_size(phys_w, phys_h);

        let src_id = self.source.source_id();
        let Some(frame) = self.source.latest_frame() else {
            let uniforms = VideoUniforms {
                scale_x: 1.0,
                scale_y: 1.0,
                has_frame: 0.0,
                _pad: 0.0,
            };
            queue.write_buffer(&pipeline.uniform_buffer, 0, &uniforms.to_bytes());
            return;
        };

        let expected_bytes = frame.stride.saturating_mul(frame.height as usize);
        if frame.width == 0 || frame.height == 0 || frame.pixels.len() < expected_bytes {
            return;
        }

        if pipeline.tex_width != frame.width || pipeline.tex_height != frame.height {
            let (texture, bind_group) = VideoPipeline::create_texture_and_bind_group(
                device,
                &pipeline.bind_group_layout,
                &pipeline.sampler,
                &pipeline.uniform_buffer,
                frame.width,
                frame.height,
            );
            pipeline.texture = texture;
            pipeline.bind_group = bind_group;
            pipeline.tex_width = frame.width;
            pipeline.tex_height = frame.height;
            pipeline.uploaded_gen = 0;
        }

        if pipeline.uploaded_source_id != src_id || pipeline.uploaded_gen != frame.generation {
            queue.write_texture(
                wgpu::TexelCopyTextureInfo {
                    texture: &pipeline.texture,
                    mip_level: 0,
                    origin: wgpu::Origin3d::ZERO,
                    aspect: wgpu::TextureAspect::All,
                },
                &frame.pixels[..expected_bytes],
                wgpu::TexelCopyBufferLayout {
                    offset: 0,
                    bytes_per_row: Some(frame.stride as u32),
                    rows_per_image: Some(frame.height),
                },
                wgpu::Extent3d {
                    width: frame.width,
                    height: frame.height,
                    depth_or_array_layers: 1,
                },
            );
            pipeline.uploaded_source_id = src_id;
            pipeline.uploaded_gen = frame.generation;
        }

        let (scale_x, scale_y) = compute_aspect_scale(
            frame.width,
            frame.height,
            bounds.width * scale,
            bounds.height * scale,
        );
        let uniforms = VideoUniforms {
            scale_x,
            scale_y,
            has_frame: 1.0,
            _pad: 0.0,
        };
        queue.write_buffer(&pipeline.uniform_buffer, 0, &uniforms.to_bytes());
    }

    fn draw(
        &self,
        pipeline: &Self::Pipeline,
        render_pass: &mut wgpu::RenderPass<'_>,
    ) -> bool {
        render_pass.set_pipeline(&pipeline.render_pipeline);
        render_pass.set_bind_group(0, &pipeline.bind_group, &[]);
        render_pass.draw(0..3, 0..1);
        true
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn aspect_scale_handles_letterbox_pillarbox_and_exact_fit() {
        // Exact 16:9 fit
        let (sx, sy) = compute_aspect_scale(1920, 1080, 1280.0, 720.0);
        assert!((sx - 1.0).abs() < 1e-4 && (sy - 1.0).abs() < 1e-4);

        // Ultrawide 21:9 inside 16:9 viewport -> letterbox (sy < 1.0, sx == 1.0)
        let (sx, sy) = compute_aspect_scale(2560, 1080, 1920.0, 1080.0);
        assert!((sx - 1.0).abs() < 1e-4);
        assert!((sy - 0.75).abs() < 1e-3);

        // Vertical 9:16 inside 16:9 viewport -> pillarbox (sx < 1.0, sy == 1.0)
        let (sx, sy) = compute_aspect_scale(1080, 1920, 1920.0, 1080.0);
        assert!((sy - 1.0).abs() < 1e-4);
        assert!((sx - (9.0f32 / 16.0) / (16.0f32 / 9.0)).abs() < 1e-3);

        // Zero dimensions fall back safely to (1, 1)
        assert_eq!(compute_aspect_scale(0, 1080, 1280.0, 720.0), (1.0, 1.0));
    }

    #[test]
    fn rgb0_to_rgba_forces_opaque_alpha_without_mutating_rgb() {
        let rgb0 = [10u8, 20, 30, 0, 200, 150, 100, 42];
        let rgba = rgb0_to_rgba_opaque(&rgb0);
        assert_eq!(rgba, vec![10, 20, 30, 255, 200, 150, 100, 255]);
    }
}
