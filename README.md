# not_doing

> "Look at all the things I'm not doing."
> DHH, building a blog in 15 minutes, 2005

Rails keeps taking on work that apps used to do themselves. Old apps rarely notice, because the code they wrote still works.

`not_doing` reads a Rails app and lists what it still maintains that Rails, or a better-maintained gem, now does for it. For each one it says what replaces it, which Rails version shipped that, how much of your code touches it, the effort to move, and what the replacement doesn't cover.

```bash
gem install not_doing
not-doing /path/to/your/app
not-doing --format markdown /path/to/your/app > not_doing.md   # every location, to paste into an issue
```

The report opens with a one-line summary, then lists findings in this order:

- **Rails already does this:** Rails does the same thing on the version you're on. No upgrade needed.
- **Dead upstream:** the gem is archived or deprecated, so it has to go either way.
- **After upgrading to Rails X:** what that upgrade lets you stop doing.
- **Options, your call:** Rails or another gem offers a trade-off (Solid Queue for Sidekiq, say). Whether it fits is up to your team.

It only reads files and never runs the app. Rules live in `data/rules.yml`.

## Development

```bash
bundle install
ruby -Ilib test/not_doing_test.rb
```
