import
  std/os,
  ../sources

export sources

const
  Revision* = "3eb15387addf2861e07fbc02c3aa628725199333"
  Repository = "https://github.com/alacritty/alacritty.git"
  Tests = "alacritty_terminal/tests"

proc fixtures*(folder = ""): string =
  ## Checks out just the recording catalog and its reference files.
  let root = checkout(
    "alacritty",
    Repository,
    Revision,
    folder,
    @[Tests & "/ref.rs", Tests & "/ref/"]
  )
  root / Tests
