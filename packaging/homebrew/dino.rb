cask "dino" do
  version "0.77"
  sha256 "b43dd70c043002a84a6cb5c23dde6e7d43f83c5e289c7dddb248ab1e838bb458"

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

