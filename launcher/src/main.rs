//! Saints Reborn launcher for Linux handhelds: ARM64 (ArmadaOS on the Retroid
//! Pocket 6, or any aarch64 Linux) and x86-64 (SteamOS on the ROG Ally or the
//! Steam Deck, or any x86-64 Linux). Builds the game from the player's own
//! Saints Row disc with this repository's scripts, keeps it up to date, plays
//! it and adds it to Steam.

mod app;
mod tasks;

fn help() -> String {
    format!(
        "Saints Reborn launcher

Without options the launcher window opens. It builds Saints Reborn in
~/.local/share/{} from your own Saints Row (Xbox 360) disc
image, with the scripts of https://github.com/Ken5998/saints-reborn-arm64.

  --help     this text
  --version  the launcher's version",
        tasks::DATA_FOLDER
    )
}

fn main() {
    match std::env::args().nth(1).as_deref() {
        Some("--help" | "-h") => {
            println!("{}", help());
            return;
        }
        Some("--version" | "-V") => {
            println!("{}", env!("CARGO_PKG_VERSION"));
            return;
        }
        _ => {}
    }

    let options = eframe::NativeOptions {
        viewport: eframe::egui::ViewportBuilder::default()
            .with_title("Saints Reborn")
            .with_app_id("saintsreborn-launcher")
            .with_inner_size([860.0, 620.0])
            .with_min_inner_size([640.0, 480.0]),
        ..Default::default()
    };
    let result = eframe::run_native(
        "Saints Reborn",
        options,
        Box::new(|cc| {
            cc.egui_ctx.set_theme(eframe::egui::Theme::Dark);
            Ok(Box::new(app::LauncherApp::new(cc.egui_ctx.clone())))
        }),
    );
    if let Err(e) = result {
        eprintln!("The launcher window could not open: {e}");
        std::process::exit(1);
    }
}
