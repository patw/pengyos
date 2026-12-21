//! Pengy Paint (`pengyos-paint`): fast screenshot markup & image annotation app.

use std::path::PathBuf;

use anyhow::{Result, bail};
use clap::Parser;
use pengyos_paint::model::{Annotation, Document, Point};
use pengyos_paint::render;

#[derive(Parser)]
#[command(
    name = "pengyos-paint",
    version,
    about = "Pengy Paint: fast screenshot markup and simple image editor"
)]
struct Cli {
    /// Image file to open in the editor (or process in headless CLI mode).
    file: Option<PathBuf>,

    /// Immediately trigger a desktop screenshot via the COSMIC portal on launch.
    #[arg(long)]
    screenshot: bool,

    /// Print image dimensions and exit (headless CLI mode).
    #[arg(long)]
    info: bool,

    /// Crop to X,Y,W,H and write to --output (headless CLI mode).
    #[arg(long, value_name = "X,Y,W,H")]
    crop: Option<String>,

    /// Pixelate-redact X,Y,W,H and write to --output (headless CLI mode).
    #[arg(long, value_name = "X,Y,W,H")]
    redact: Option<String>,

    /// Output path for headless --crop / --redact operations.
    #[arg(short, long)]
    output: Option<PathBuf>,
}

fn main() -> Result<()> {
    let cli = Cli::parse();

    // Headless CLI operations (useful for scripts and automated checks).
    if cli.info || cli.crop.is_some() || cli.redact.is_some() {
        let input = cli
            .file
            .as_ref()
            .ok_or_else(|| anyhow::anyhow!("an input image file is required for CLI mode"))?;
        let img = render::load_image_file(input)?;
        if cli.info {
            println!("{}x{} ({})", img.width(), img.height(), input.display());
            return Ok(());
        }
        let mut doc = Document::from_image(img);
        if let Some(ref spec) = cli.redact {
            let (x, y, w, h) = render::parse_rect_arg(spec)?;
            doc.push_annotation(Annotation::Redact {
                start: Point::new(x as f32, y as f32),
                end: Point::new((x + w) as f32, (y + h) as f32),
                block_size: 16,
            });
        }
        if let Some(ref spec) = cli.crop {
            let (x, y, w, h) = render::parse_rect_arg(spec)?;
            if !doc.apply_crop(x, y, w, h) {
                bail!("crop rectangle {spec} is outside image bounds");
            }
        }
        let out = cli
            .output
            .as_ref()
            .ok_or_else(|| anyhow::anyhow!("--output PATH is required for --crop/--redact"))?;
        let flat = render::flatten(&doc);
        render::save_image(&flat, out)?;
        println!(
            "Wrote {}x{} to {}",
            flat.width(),
            flat.height(),
            out.display()
        );
        return Ok(());
    }

    #[cfg(feature = "cosmic")]
    {
        pengyos_paint::app::run(cli.file, cli.screenshot).map_err(|e| anyhow::anyhow!("{e}"))
    }

    #[cfg(not(feature = "cosmic"))]
    {
        let _ = (cli.file, cli.screenshot);
        bail!("GUI requires the `cosmic` feature; pass --info, --crop, or --redact for CLI mode");
    }
}
