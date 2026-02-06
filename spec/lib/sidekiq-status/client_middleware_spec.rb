require 'spec_helper'

describe Sidekiq::Status::ClientMiddleware do

  let!(:redis) { Sidekiq.redis { |conn| conn } }
  let!(:job_id) { SecureRandom.hex(12) }

  before do
    allow(SecureRandom).to receive(:hex).once.and_return(job_id)
  end

  describe "without :expiration parameter" do

    it "sets queued status" do
      expect(StubJob.perform_async 'arg1' => 'val1').to eq(job_id)
      expect(redis.hget("sidekiq:status:#{job_id}", :status)).to eq('queued')
      expect(Sidekiq::Status::queued?(job_id)).to be_truthy
    end

    it "sets status hash ttl" do
      expect(StubJob.perform_async 'arg1' => 'val1').to eq(job_id)
      expect(1..Sidekiq::Status::DEFAULT_EXPIRY).to cover redis.ttl("sidekiq:status:#{job_id}")
    end

    context "when redis_pool passed" do
      it "uses redis_pool" do
        redis_pool = double(:redis_pool)
        allow(redis_pool).to receive(:with)
        expect(Sidekiq).to_not receive(:redis)
        Sidekiq::Status::ClientMiddleware.new.call(StubJob, {'jid' => SecureRandom.hex}, :queued, redis_pool) do end
      end
    end

    context "when redis_pool is not passed" do
      it "uses Sidekiq.redis" do
        allow(Sidekiq).to receive(:redis)
        Sidekiq::Status::ClientMiddleware.new.call(StubJob, {'jid' => SecureRandom.hex}, :queued) do end
      end
    end

    context "when first argument is a string containing substring 'job_class'" do
      it "uses the constantized class name" do
        expect(StubJob.perform_async 'a string with job_class inside').to eq(job_id)
        expect(redis.hget("sidekiq:status:#{job_id}", :status)).to eq('queued')
        expect(Sidekiq::Status::queued?(job_id)).to be_truthy
        expect(Sidekiq::Status::get_all(job_id)).to include('worker' => 'StubJob')
      end
    end
  end

  describe "with :expiration parameter" do

    let(:huge_expiration) { Sidekiq::Status::DEFAULT_EXPIRY * 100 }

    # Ensure client middleware is loaded with an expiration parameter set
    before do
      client_middleware expiration: huge_expiration
    end

    it "overwrites default expiry value" do
      StubJob.perform_async 'arg1' => 'val1'
      expect((Sidekiq::Status::DEFAULT_EXPIRY+1)..huge_expiration).to cover redis.ttl("sidekiq:status:#{job_id}")
    end

  end

  describe "with scheduled jobs" do
    it "stores scheduled_at in status hash" do
      scheduled_time = Time.now.to_f + 3600
      StubJob.perform_at(scheduled_time)
      expect(redis.hget("sidekiq:status:#{job_id}", "scheduled_at")).to eq(scheduled_time.to_s)
    end

    it "extends TTL to cover scheduled time plus default expiration" do
      delay = 7200
      scheduled_time = Time.now.to_f + delay
      StubJob.perform_at(scheduled_time)
      ttl = redis.ttl("sidekiq:status:#{job_id}")
      expect(ttl).to be > Sidekiq::Status::DEFAULT_EXPIRY
      expect(ttl).to be <= delay + Sidekiq::Status::DEFAULT_EXPIRY
    end

    it "does not store scheduled_at for immediate jobs" do
      StubJob.perform_async
      expect(redis.hget("sidekiq:status:#{job_id}", "scheduled_at")).to be_nil
    end
  end
end
