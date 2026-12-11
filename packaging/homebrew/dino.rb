cask "dino" do
  version "0.71"
  sha256 "dd8f12c7bddae6e64bb721e0e95563198a9125bf673353c13417d62d2d3fbf21"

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

