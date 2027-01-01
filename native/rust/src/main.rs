// Local-only adapter for Kyutai Pocket TTS (MIT). No HTTP listener or remote request API.

mod config;
mod defaults {
    pub const DEFAULT_EOS_THRESHOLD: f32 = -4.0;
    pub const DEFAULT_SAMPLER_DECODE_STEPS: usize = 1;
}
fn local(source: &str) -> anyhow::Result<std::path::PathBuf> {
    let file = std::path::Path::new(source);
    anyhow::ensure!(file.is_absolute() && file.is_file() && !file.is_symlink());
    Ok(file.to_owned())
}

mod model;
mod rng;
mod text;
mod tokenizer;
mod weights;
use anyhow::{Result, ensure};
use std::io::{Read, Write};
use std::sync::atomic::AtomicBool;
fn main() -> Result<()> {
    xn::set_num_threads(4);
    let args: Vec<_> = std::env::args().collect();
    let flow = args.len() == 4 && args[3] == "--flow";
    ensure!((args.len() == 3 || flow) && args[1].starts_with('/') && args[2].starts_with('/'));
    let (cfg, origin) = (
        config::Config::parse(&std::fs::read_to_string(local(&args[1])?)?)?,
        config::Origin::Custom(args[1].clone()),
    );
    let model = model::TtsModel::<xn::Unquantized<f32, xn::CpuDevice>>::load(
        cfg,
        origin,
        &model::LoadOptions::default(),
    )?;
    let voice = model.import_state(&local(&args[2])?)?;
    ensure!(model.sample_rate() == 24000);
    use std::sync::{Arc, atomic::Ordering, mpsc};

    let (sender, recv) = mpsc::sync_channel(1);
    std::thread::spawn(move || -> Result<()> {
        let mut cancel = Arc::new(AtomicBool::new(false));
        let mut pending: Option<mpsc::SyncSender<()>> = None;
        let mut input = std::io::stdin().lock();
        let mut size = [0u8; 4];
        while input.read_exact(&mut size).is_ok() {
            let len = u32::from_le_bytes(size) as usize;
            if len == 0 {
                cancel.store(true, Ordering::Release);
                pending.take();
                continue;
            }
            if flow && len == u32::MAX as usize {
                if let Some(tx) = &pending {
                    let _ = tx.try_send(());
                }
                continue;
            }
            ensure!(len <= 2048);
            let mut text = vec![0u8; len];
            input.read_exact(&mut text)?;
            cancel = Arc::new(AtomicBool::new(false));
            let (tx,rx) = mpsc::sync_channel(1);
            pending = Some(tx);
            sender.try_send((text, cancel.clone(),rx)).map_err(|_|anyhow::anyhow!("busy"))?;
        }
        Ok(())
    });
    let mut out = std::io::stdout();
    out.write_all(if flow {b"C1"} else {b"OK"})?;
    out.flush()?;
    for (text, stop, mut credit) in recv {
        let credit = &mut credit;
        model.generate_audio_stream(
            &voice,
            std::str::from_utf8(&text)?,
            50,
            None,
            &stop,
            &mut |pcm| {
                if !stop.load(Ordering::Acquire) && !pcm.is_empty() {
                    let bytes: Vec<u8> = pcm
                        .iter()
                        .flat_map(|&v| ((v.clamp(-1.0, 1.0) * 32767.0) as i16).to_le_bytes())
                        .collect();
                    out.write_all(&(bytes.len() as u32).to_le_bytes())?;
                    out.write_all(&bytes)?;
                    out.flush()?;
                    if flow && (&mut *credit).recv_timeout(std::time::Duration::from_secs(5)).is_err() {
                        stop.store(true, Ordering::Release);
                    }
                }
                Ok(())
            },
        )?;
        let ack = if stop.load(Ordering::Acquire) {
            u32::MAX
        } else {
            0
        };
        out.write_all(&ack.to_le_bytes())?;
        out.flush()?;
    }
    Ok(())
}
