# Look at all the things they're not doing

<!-- GIF: DHH, "Look at all the things I'm not doing", from the 2005 blog-in-15-minutes screencast. Waiting on the clip. -->

In 2005 DHH built a blog in fifteen minutes and kept stopping to say "look at all the things I'm not doing." Twenty years on, Rails is still taking work off apps: caching to Redis, read replicas, bulk inserts, attribute normalization, per-request state. An app that wrote its own version, or added a gem for it, keeps maintaining that code until someone notices Rails now does it.

Four big open-source Rails apps noticed. I ran [not_doing](https://github.com/aslam/not_doing) over 80 of their releases (every minor release of Mastodon and Discourse, Forem every six months since 2018, Redmine from 5.0) and traced each finding that went away to the commit that made it go away. Below are the moves they made, in their maintainers' words. Each one is code those teams no longer own.

## Mastodon

- **redis-rails → Rails' built-in `:redis_cache_store`.** Part of [Prepare Mastodon for Rails 6](https://github.com/mastodon/mastodon/pull/15911) (#15911, 2021). Rails has shipped a Redis cache store since 5.2.
- **makara → Rails multiple databases.** [First pass at multi-database for read replica using Rails native adapter](https://github.com/mastodon/mastodon/pull/25693) (#25693, 2023, on Rails 6.1). Read replicas and role switching have been in Rails since 6.0.
- **Hand-rolled `before_validation` cleanup → `normalizes`.** [Use Rails 7.1 `normalizes` feature](https://github.com/mastodon/mastodon/pull/27521) (#27521) landed the day after Mastodon's [Rails 7.1 update](https://github.com/mastodon/mastodon/pull/25963) (#25963), followed by one model at a time: [webhook events](https://github.com/mastodon/mastodon/pull/27605), [custom emoji domains](https://github.com/mastodon/mastodon/pull/28624), [usernames](https://github.com/mastodon/mastodon/pull/28646), [user values](https://github.com/mastodon/mastodon/pull/28650), [filter contexts](https://github.com/mastodon/mastodon/pull/27602). By v4.3.0, ten models declared `normalizes`.

## Forem

- **rails_12factor → Rails' own log and static-file settings.** [Removed](https://github.com/forem/forem/commit/7c16c85ee6a01a08121117219fa15dcd95abf37b) in 2018, on Rails 5.1. Since Rails 5.0, new apps read `RAILS_LOG_TO_STDOUT` and `RAILS_SERVE_STATIC_FILES`, which do what the gem did.
- **redis-rails → `:redis_cache_store`.** [Switch external redis_store to Rails supported redis_cache_store](https://github.com/forem/forem/pull/5282) (#5282, 2019), then [Remove redis-rails gem](https://github.com/forem/forem/pull/15944) (#15944, 2022).
- **activerecord-import → `insert_all` and `upsert_all`.** [Replace activerecord-import with Rails 6 insert_all and upsert_all](https://github.com/forem/forem/pull/8407) (#8407, 2020).
- **DatabaseCleaner → plain transactional tests.** [Use normal db transactions around tests](https://github.com/forem/forem/pull/13035) (#13035, 2021). Since Rails 5.1, system tests share the test's connection, so transactions cover them too.
- **Webpacker and Uglifier → jsbundling-rails and Terser.** [Replace Webpacker with Esbuild](https://github.com/forem/forem/pull/20470) (#20470, 2024).

## Discourse

- **test_after_commit → nothing.** Dropped in [Upgrade to Rails 5](https://github.com/discourse/discourse/commit/898ee935477f9bf584b6aa080e0ba641d50cbcdd) (2017). Since Rails 5.0, `after_commit` callbacks fire inside transactional tests, which is all the gem was for.

## Redmine

- **request_store → `ActiveSupport::CurrentAttributes`.** [Replace request_store with ActiveSupport::CurrentAttributes](https://www.redmine.org/issues/39110) (#39110, 2023), shipped in Redmine 6.0. `CurrentAttributes` has been in Rails since 5.2.

## Not every move goes to Rails

Some gems simply die upstream, and the right move is a maintained successor:

- Mastodon: [Switch from unmaintained paperclip to kt-paperclip](https://github.com/mastodon/mastodon/pull/16724) (#16724, 2021), and [annotate to annotaterb](https://github.com/mastodon/mastodon/pull/30232) (#30232, 2024).
- Discourse: [therubyracer to mini_racer](https://github.com/discourse/discourse/commit/695773db1c3af0142a92cc25d4fe6e852b71e698) (2016), and annotate to annotaterb as part of its [Rails 8.0.2 upgrade](https://github.com/discourse/discourse/commit/0eab7daea450e1d7e416c46a23aaaf95687d4855) (2025).

not_doing lists those under "Dead upstream", apart from Rails replacements.

## What it finds in your app

```bash
gem install not_doing
not-doing /path/to/your/app
```

It reads `Gemfile.lock` and your source, never runs the app, and reports in four groups: what the Rails you're on already does, gems that are dead upstream, what an upgrade would let you drop, and options for your team to weigh. That last group is where Sidekiq versus Solid Queue or Devise versus the authentication generator lands: Mastodon, Forem and Discourse all still run Sidekiq, and that's a choice, not a miss.

Every finding comes with where your code uses it, the effort to move, what the replacement doesn't cover, and a link to the Rails docs or the deprecation notice behind it.

Thanks to the Mastodon, Forem, Discourse and Redmine maintainers, whose public history made this possible to check. Each of these moves is a small, unglamorous PR that left their codebase lighter.
