# Roadmap

What's planned, roughly in order. still_doing stays read-only, static and offline: it reads the app's `Gemfile.lock` and source, and never changes or runs the app.

## Planned

- [ ] More rules for the app's own code, from the Rails release notes 5.0 to 8.1, each with a near miss so it stays quiet on code that only looks similar
- [ ] Hand-rolled tokens → `generates_token_for` (Rails 7.1), once there's a pattern tight enough
- [ ] `where.not(id: x.id)` → `excluding` (Rails 7.0), once it can tell a record from `params.id`
- [ ] `--format json`: the same findings, versioned
- [ ] `--version`

## Not planned

- Removing gems or rewriting code
- Judging automatically whether a replacement fits the app
- Calling rubygems.org or any other network service
- Time estimates

Ideas and requests are welcome in [issues](https://github.com/aslam/still_doing/issues).
