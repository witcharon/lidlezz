# Homebrew cask. release.sh fills VERSION/SHA256/URL and writes homebrew/lidlezz.rb; copy it into your tap.
cask "lidlezz" do
  version "0.4.0"
  sha256 "e467cb7aec0b368dfa416e95f6fd5dc8a971944f41024f6d3674225838d6aaf4"

  url "https://github.com/witcharon/lidlezz/releases/download/v0.4.0/Lidlezz-0.4.0.dmg"
  name "Lidlezz"
  desc "Keep coding agents running with the MacBook lid closed"
  homepage "https://lidlezz.app"

  depends_on macos: :sonoma
  depends_on arch: :arm64

  app "Lidlezz.app"
  binary "#{appdir}/Lidlezz.app/Contents/MacOS/lidlezz"

  uninstall quit: "com.cansincengiz.lidlezz"
  zap trash: [
    "~/Library/Application Support/Lidlezz",
    "~/Library/Preferences/com.cansincengiz.lidlezz.settings.plist",
  ]
end
