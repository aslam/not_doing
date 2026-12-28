# still_doing

> "Look at all the things I'm not doing."
> DHH, building a blog in 15 minutes, 2005

This is what your app is still doing.

Rails keeps taking on work that apps used to do themselves. Old apps rarely notice, because the code they wrote still works.

`still_doing` reads a Rails app and lists what it still maintains that Rails, or a better-maintained gem, now does for it. For each one it says what replaces it, which Rails version shipped that, where your code touches it, the effort to move, and what the replacement doesn't cover.

It is the other half of [rails-preflight](https://github.com/aslam/rails-preflight): preflight tells you what an upgrade will cost, `still_doing` tells you what you get to stop owning.

## Usage

```bash
gem install still_doing
still-doing /path/to/your/app
```

This gem was called `not_doing` up to 0.1.2. If you have that one, `gem uninstall not_doing` and install `still_doing`; the options are the same.

Run it from the app's root and the path can be left out. It reads Rails apps only, and needs the app's `Gemfile.lock`.

| Option | |
|---|---|
| `--format text` | The default. Shows up to 5 locations per finding. |
| `--format markdown` | Same findings, every location listed. Paste it into an issue or hand it to whoever does the removal. |
| `--help` | Usage. |

```bash
still-doing --format markdown > still_doing.md
```

## Sample report

A small example app on Rails 6.1:

```
still_doing: Rails 6.1.7 at ~/code/shop

Rails 6.1.7 already replaces 1 gem here. 1 gem is dead upstream. An upgrade replaces 1 more gem. 1 more is a trade-off for the team to weigh.

Rails 6.1.7 already does this, no upgrade needed
  request_store → ActiveSupport::CurrentAttributes (Rails 5.2)
    You maintain: the gem + 2 uses in 2 files
    Effort:       S. Define a Current class and swap RequestStore.store[:x] for Current.x.
    Caveat:       Values reset per request and per job. Check any thread or background use.
    Where:        app/controllers/application_controller.rb:2
                  app/models/audit.rb:2

Dead upstream, has to go either way
  paperclip → Active Storage (Rails 5.2)
    You maintain: the gem + 2 uses in 1 file
    Removes:      Paperclip, unmaintained since 2018
    Effort:       L. Copy attachment rows into active_storage_blobs/attachments, then switch models to has_one_attached.
    Caveat:       Needs a data migration of every existing attachment. Styles become variants.
    Where:        app/models/user.rb:3
                  app/models/user.rb:4

After upgrading to Rails 7.1
  strip_attributes → normalizes (needs Rails 7.1)
    You maintain: the gem + 1 use in 1 file
    Effort:       S. normalizes :field, with: -> { _1.strip }
    Where:        app/models/user.rb:2

Options, your call
  sidekiq → Solid Queue, a separate gem, default in new 8.0 apps (needs Rails 7.1)
    You maintain: the gem + 2 uses in 2 files
    Removes:      Redis, if nothing else uses it
    Effort:       L. Move workers to ActiveJob classes on the solid_queue adapter.
    Caveat:       Sidekiq Pro/Enterprise features (batches, rate limiting) have no direct equivalent. Higher DB load.
    Where:        app/workers/export_worker.rb:2
                  app/workers/report_worker.rb:2
```

## Reading the report

The first line counts what nobody will argue with. Findings follow in this order:

1. **Rails already does this.** Rails ships a replacement on the version you're on, no upgrade needed. Check the caveat before you remove anything: a replacement can differ in the details, such as token format or how nil is handled.
2. **Dead upstream.** The gem is archived or deprecated by its maintainers, so it has to go either way. The report names what replaces it.
3. **After upgrading to Rails X.** Rails ships a replacement from version X, with the same check against the caveat. One group per version, lowest first.
4. **Options, your call.** Rails or another gem offers a trade-off, such as Solid Queue for Sidekiq or the authentication generator for Devise. The caveat says what you'd give up. Whether it fits is your team's decision, and the tool doesn't try to make it.

Each finding has:

- **You maintain:** the gem, plus how many times your code uses it, in how many files.
- **Where:** `path:line` of each use.
- **Removes:** anything that goes with it, such as Redis or a native dependency.
- **Effort:** S (hours), M (days) or L (weeks), and how to move.
- **Caveat:** what the replacement doesn't cover.
- **Source:** where the replacement, or the gem's deprecation, is documented.

## How it works

- Reads `Gemfile.lock` for the Rails version and the gems the Gemfile lists directly. Gems pulled in by other gems aren't flagged: they aren't the app's choice.
- Reads the `Gemfile` as text for each gem's groups, so a gem that only matters in some groups (dotenv in development and test) isn't flagged. It isn't evaluated.
- Also matches a few patterns in the app's own code that Rails now ships, such as a `before_validation` that strips or downcases (`normalizes`).
- Matches each rule's usage pattern against `.rb`, `.erb`, `.rake`, `.haml` and `.slim` files under `app`, `lib`, `config`, `db`, `spec` and `test`.
- Never runs the app, never calls the network. Same app, same report.

Counts come from a regex per gem, so they size the work rather than prove every match. Check the locations before you plan around them.

## What it doesn't do

- Remove gems or rewrite code.
- Decide whether a replacement fits your app. The caveat says what it doesn't cover.
- Look anything up on rubygems.org. The list of replacements is hand-curated.

## Rules

Rules live in [`data/rules.yml`](data/rules.yml), one per gem or per pattern in the app's own code. A gem rule:

```yaml
- gem: request_store
  kind: drop-in            # drop-in, dead or alternative
  replacement: ActiveSupport::CurrentAttributes
  since: "5.2"             # Rails version that ships the replacement; omit for a gem-to-gem successor
  usage: 'RequestStore'    # regex matched against app source
  effort: S                # S, M or L
  how: Define a Current class and swap RequestStore.store[:x] for Current.x.
  caveat: Values reset per request and per job. Check any thread or background use.
```

A rule for the app's own code has a `name` instead of a `gem`, and shows up only where `usage` matches:

```yaml
- name: token set from SecureRandom
  kind: drop-in
  replacement: has_secure_token
  since: "5.0"
  usage: '\bself\.\w*token\s*\|?\|?=\s*SecureRandom\.(?:urlsafe_base64|base58|hex|alphanumeric)'
  effort: S
  how: Declare has_secure_token :token on the model and delete the method that set it.
```

`removes` and `caveat` are optional, and so are three ways to stay quiet where the advice doesn't apply:

```yaml
  paths: ['config/routes*.rb']              # globs; usage is searched only in matching files
  skip_files_matching: 'rails/health#show'  # regex; a file that matches isn't searched for usage
  skip_if_only_in: [development, test]      # Gemfile groups; a gem declared only in these isn't flagged
```

Quote any value containing `: `. A rule with `usage` needs a test line it matches in `HITS`, and a code rule also needs a near miss it doesn't match in `NEAR_MISSES`.

A missing gem, or a rule that's wrong for your app, is worth an issue or a pull request.

What's planned is in [ROADMAP.md](ROADMAP.md).

## Development

```bash
bundle install
ruby -Ilib test/still_doing_test.rb
```

## License

[MIT](LICENSE.txt)
