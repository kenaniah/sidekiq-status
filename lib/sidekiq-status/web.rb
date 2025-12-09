# adapted from https://github.com/cryo28/sidekiq_status
require_relative 'helpers'

module Sidekiq::Status
  # Hook into *Sidekiq::Web* Sinatra app which adds a new "/statuses" page
  module Web
    # Location of Sidekiq::Status::Web static assets and templates
    ROOT = File.expand_path("../../web", File.dirname(__FILE__))
    VIEW_PATH = File.expand_path("views", ROOT)

    DEFAULT_PER_PAGE_OPTS = [25, 50, 100].freeze
    DEFAULT_PER_PAGE = 25

    class << self
      def per_page_opts= arr
        @per_page_opts = arr
      end
      def per_page_opts
        @per_page_opts || DEFAULT_PER_PAGE_OPTS
      end
      def default_per_page= val
        @default_per_page = val
      end
      def default_per_page
        @default_per_page || DEFAULT_PER_PAGE
      end
    end

    def self.registered(app)

      app.helpers Helpers

      app.get '/statuses' do

        jids = Sidekiq::Status.redis_adapter do |conn|
          conn.scan(match: 'sidekiq:status:*', count: 100).map do |key|
            key.split(':').last
          end.uniq
        end
        @statuses = []

        jids.each do |jid|
          status = Sidekiq::Status::get_all jid
          next if !status || status.count < 2
          status = add_details_to_status(status)
          @statuses << status
        end

        sort_by = has_sort_by?(safe_url_params("sort_by")) ? safe_url_params("sort_by") : "updated_at"
        sort_dir = "asc"

        if safe_url_params("sort_dir") == "asc"
          @statuses = @statuses.sort { |x,y| (x[sort_by] <=> y[sort_by]) || -1 }
        else
          sort_dir = "desc"
          @statuses = @statuses.sort { |y,x| (x[sort_by] <=> y[sort_by]) || 1 }
        end

        if safe_url_params("status") && safe_url_params("status") != "all"
          @statuses = @statuses.select {|job_status| job_status["status"] == safe_url_params("status") }
        end

        # Filter by worker name (case-insensitive partial match)
        if safe_url_params("worker") && !safe_url_params("worker").empty?
          worker_query = safe_url_params("worker").downcase
          @statuses = @statuses.select {|job_status| job_status["worker"]&.downcase&.include?(worker_query) }
        end

        # Sidekiq pagination
        @total_size = @statuses.count
        @count = safe_url_params("per_page") ? safe_url_params("per_page").to_i : Sidekiq::Status::Web.default_per_page
        @count = @total_size if safe_url_params("per_page") == 'all'
        @current_page = safe_url_params("page").to_i < 1 ? 1 : safe_url_params("page").to_i
        @statuses = @statuses.slice((@current_page - 1) * @count, @count)

        @headers = [
          {id: "worker", name: "Worker / JID", class: nil, url: nil},
          {id: "args", name: "Arguments", class: nil, url: nil},
          {id: "status", name: "Status", class: nil, url: nil},
          {id: "updated_at", name: "Last Updated", class: nil, url: nil},
          {id: "pct_complete", name: "Progress", class: nil, url: nil},
          {id: "elapsed", name: "Time Elapsed", class: nil, url: nil},
          {id: "eta", name: "ETA", class: nil, url: nil},
        ]

        args = request.params

        @headers.each do |h|
          h[:url] = "statuses?" + args.merge("sort_by" => h[:id], "sort_dir" => (sort_by == h[:id] && sort_dir == "asc") ? "desc" : "asc").map{|k, v| "#{k}=#{CGI.escape v.to_s}"}.join("&")
          h[:class] = "sorted_#{sort_dir}" if sort_by == h[:id]
        end

        erb(sidekiq_status_template(:statuses))
      end

      app.get '/statuses/:jid' do
        job = Sidekiq::Status::get_all safe_route_params(:jid)

        if job.empty?
          throw :halt, [404, {"Content-Type" => "text/html"}, [erb(sidekiq_status_template(:status_not_found))]]
        else
          @status = add_details_to_status(job)
          erb(sidekiq_status_template(:status))
        end
      end

      # Handles POST requests with method override for statuses
      app.post '/statuses' do
        case safe_url_params("_method")
        when 'put'
          # Retries a failed job from the status list
          retry_job_action
        when 'delete'
          # Removes a completed job from the status list
          delete_job_action
        else
          throw :halt, [405, {"Content-Type" => "text/html"}, ["Method not allowed"]]
        end
      end

      # Retries a failed job from the status list
      app.put '/statuses' do
        retry_job_action
      end

      # Removes a completed job from the status list
      app.delete '/statuses' do
        delete_job_action
      end
    end
  end
end

unless defined?(Sidekiq::Web)
  require 'sidekiq/web'
end

if Sidekiq.major_version >= 8
  Sidekiq::Web.configure do |config|
    config.register_extension(
      Sidekiq::Status::Web,
      name: 'statuses',
      tab: ['Statuses'],
      index: ['statuses'],
      root_dir: Sidekiq::Status::Web::ROOT,
      asset_paths: ['javascripts', 'stylesheets']
    )
  end
elsif Gem::Version.new(Sidekiq::VERSION) >= Gem::Version.new('7.3.0')
  Sidekiq::Web.configure do |config|
    config.register(
      Sidekiq::Status::Web,
      name: 'statuses',
      tab: ['Statuses'],
      index: 'statuses'
    )
  end
else
  Sidekiq::Web.register(Sidekiq::Status::Web)
  Sidekiq::Web.tabs["Statuses"] = "statuses"
end

["per_page", "sort_by", "sort_dir", "status", "worker"].each do |key|
  Sidekiq::WebHelpers::SAFE_QPARAMS.push(key)
end

# Register custom JavaScript and CSS assets
ASSETS_PATH = File.expand_path('../../../web', __FILE__)

Sidekiq::Web.use Rack::Static,
  urls: ['/assets'],
  root: ASSETS_PATH,
  cascade: true,
  header_rules: [[:all, { 'cache-control' => 'private, max-age=86400' }]]
