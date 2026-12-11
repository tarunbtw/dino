cask "dino" do
  version "0.70"
  sha256 "57c37c0e128bfa0a6b5bf2e351d037e716a2ce0ca88193bb3995d4d24d4dbaa5"

  url "https://github.com/tarunbtw/dino/releases/download/v#{version}/Dino-#{version}.zip"
  name "Dino"
  desc "Ultra-lightweight WebKit browser engine and agent runtime"
  homepage "https://github.com/tarunbtw/dino"

  depends_on macos: :sequoia

  app "Dino.app"
  binary "#{appdir}/Dino.app/Contents/MacOS/Dino", target: "dino"

  postflight_steps do
    on_macos do
      run "/usr/bin/xattr", args: ["-dr", "com.apple.quarantine", "{{appdir}}/Dino.app"]
    end
  end

  zap trash: [
    "~/.dino",
    "~/Library/Application Support/dino",
    "~/Library/Application Support/Dino",
    "~/Library/Caches/tarun.dino",
    "~/Library/HTTPStorages/tarun.dino",
    "~/Library/Preferences/tarun.dino.plist",
    "~/Library/Saved Application State/tarun.dino.savedState",
    "~/Library/WebKit/tarun.dino",
  ]
end

