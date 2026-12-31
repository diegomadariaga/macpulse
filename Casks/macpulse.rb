cask "macpulse" do
  version "1.5.0"
  sha256 :no_check # Updated automatically with exact SHA-256 on release

  url "https://github.com/diegomadariaga/macpulse/releases/download/v#{version}/MacPulse.dmg"
  name "MacPulse"
  desc "Lightweight native macOS system monitor for Apple Silicon in the menu bar"
  homepage "https://github.com/diegomadariaga/macpulse"

  depends_on macos: ">= :sonoma"
  depends_on arch: :arm64

  app "MacPulse.app"

  postflight do
    system_command "/usr/bin/xattr",
                   args: ["-dr", "com.apple.quarantine", "#{appdir}/MacPulse.app"],
                   sudo: false
  end

  zap trash: [
    "~/Library/LaunchAgents/com.diegomadariaga.macpulse.plist",
    "~/Library/Preferences/com.diegomadariaga.macpulse.plist",
    "~/Library/Application Support/MacPulse",
  ]
end
