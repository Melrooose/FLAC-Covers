# Contributing

Bug reports and pull requests are welcome.

## Reporting a bug

Open an issue and include:

- your macOS version and whether your Mac is Intel or Apple silicon
- what you did, what you expected and what happened
- the player and its version, if a player has trouble with the files

Please do not upload copyrighted music.

## Pull requests

1. For anything bigger than a small fix, open an issue first so we can agree on the approach.
2. Fork the repo and create a branch from `main`.
3. Keep each pull request to one change.
4. Build the app and run the tests. Both must pass:

       ./build.sh
       python3 Tests/test.py dist/flaccovers

5. Describe what you changed, why, and how you tested it. Add a screenshot if the window changed.

## Rules for the code

The app changes people's music files, so these always apply:

- Never change the FLAC data itself.
- Never replace a file before the new copy has been checked.
- **Remove Added Tags** must restore the original file byte for byte.
- Never touch an ID3 tag written by another program.
- Add a test to `Tests/test.py` for any change to how files are read or written.

Also:

- Do not add dependencies. The app must build with only the Xcode Command Line Tools.
- Write code, comments and app text in English.
- Do not commit the `build` or `dist` folders.

## License

By contributing, you agree that your work is released under the [GPL 3.0](LICENSE).
