# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview

sidekiq-status is a Ruby gem that extends Sidekiq to track job status and progress. It stores job metadata in Redis and provides a web UI for monitoring. Supports Ruby 3.2+ and Sidekiq 7.0+.

## Common Commands

```bash
# Install dependencies
bundle install

# Run all tests
bundle exec rake spec

# Run tests against specific Sidekiq version
bundle exec appraisal sidekiq-7.0 rake spec
bundle exec appraisal sidekiq-8.x rake spec

# Run all Sidekiq version tests
bundle exec appraisal install
bundle exec appraisal rake spec

# Run single test file
bundle exec rspec spec/lib/sidekiq-status/worker_spec.rb

# Start IRB with library loaded
bundle exec rake irb

# Start development web server (Sidekiq UI at /sidekiq)
bundle exec rake server
```

## Architecture

### Core Components

- **Storage** (`lib/sidekiq-status/storage.rb`): Redis operations for storing/retrieving job status. Uses hash keys at `sidekiq:status:{job_id}`. All other modules include this.

- **ClientMiddleware** (`lib/sidekiq-status/client_middleware.rb`): Intercepts job enqueuing to store initial `:queued` status. Only processes jobs that include `Sidekiq::Status::Worker`.

- **ServerMiddleware** (`lib/sidekiq-status/server_middleware.rb`): Tracks job lifecycle (`:working` → `:complete`/`:failed`/`:stopped`/`:retrying`). Handles exceptions and sets appropriate status.

- **Worker** (`lib/sidekiq-status/worker.rb`): Mixin module that jobs include for progress tracking. Provides `store`, `retrieve`, `at`, `total` methods. Only jobs including this module are tracked.

- **Web** (`lib/sidekiq-status/web.rb`): Sinatra extension for Sidekiq::Web UI at `/statuses`.

### Redis Adapters

Two adapters handle Redis API differences:
- `RedisClientAdapter` - for Sidekiq 7+ (redis-client gem)
- `RedisAdapter` - for older Sidekiq versions

### Job Statuses

`:queued`, `:working`, `:retrying`, `:complete`, `:stopped`, `:failed`, `:interrupted`

### Key Pattern

`Sidekiq::Status` module methods are the public API (e.g., `Sidekiq::Status.status(job_id)`). The module extends `Storage` to access protected Redis methods.

## Testing

Tests require Redis running locally. The test suite forks actual Sidekiq server processes to test real job execution. Uses Appraisal for multi-version testing across Sidekiq 7.x and 8.x.

Test jobs are defined in `spec/support/test_jobs.rb`.
