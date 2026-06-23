# frozen_string_literal: true

require "net/http"
require "uri"
require "json"

module Eventmaker
  # Thin HTTP client for the Eventmaker REST API (v1).
  #
  # Auth is a personal API token passed as the `auth_token` query param.
  # Base URL defaults to the production host; override via EVENTMAKER_BASE_URL.
  class Client
    class Error < StandardError
      attr_reader :status, :body
      def initialize(message, status: nil, body: nil)
        super(message)
        @status = status
        @body = body
      end
    end

    DEFAULT_BASE_URL = "https://app.eventmaker.io/api/v1"

    def initialize(auth_token:, base_url: nil, open_timeout: 10, read_timeout: 30)
      raise ArgumentError, "auth_token is required" if auth_token.nil? || auth_token.empty?

      @auth_token = auth_token
      @base_url = (base_url && !base_url.empty? ? base_url : DEFAULT_BASE_URL).chomp("/")
      @open_timeout = open_timeout
      @read_timeout = read_timeout
    end

    # GET /events.json — events the token's user can manage.
    def list_events
      get("/events.json")
    end

    # GET /events/:id.json — full event object incl. guest_count, check_in_count,
    # email_count, signature_count, start_date, end_date…
    def get_event(event_id)
      get("/events/#{event_id}.json")
    end

    # GET /events/:id/guest_categories.json
    def list_guest_categories(event_id)
      get("/events/#{event_id}/guest_categories.json")
    end

    # GET /events/:id/guests.json — paginated (500/page).
    # Supports search, uid, and category[] filters.
    def list_guests(event_id, page: 1, search: nil, uid: nil, category_ids: nil)
      params = { "page" => page }
      params["search"] = search if search
      params["uid"] = uid if uid
      params["category[]"] = category_ids if category_ids && !category_ids.empty?
      get("/events/#{event_id}/guests.json", params)
    end

    # GET /events/:id/guests/statistics.json — the aggregation endpoint the
    # Eventmaker back-office "Rapports" UI uses.
    #
    #   stat_types: comma list, e.g. "count" (also "new_visits,returning")
    #   field:      grouping field, e.g. "guest_category_id", "population",
    #               "payment_status", "label_ids" (nil => default grouping)
    #   q:          search-query string of space-separated `key:value` tokens,
    #               e.g. "registered_after:2026-06-01 registered_before:2026-06-15"
    #   limit:      max number of groups returned (default server-side ~200);
    #               raise it to get the full breakdown of a high-cardinality
    #               field such as company_name. Results are sorted by count desc.
    #
    # Returns an array of { "_id" => <group>, "count" => <n>, ... }.
    def guests_statistics(event_id, stat_types: "count", field: nil, q: nil, date: nil, limit: nil)
      params = { "stat_types" => stat_types }
      params["field"] = field if field
      params["q"] = q if q && !q.empty?
      params["date"] = date if date
      params["limit"] = limit if limit
      get("/events/#{event_id}/guests/statistics.json", params)
    end

    # GET /events/:id/accesspoints.json — list check-in points (accesspoints):
    # physical access points and virtual sessions.
    def list_accesspoints(event_id)
      get("/events/#{event_id}/accesspoints.json")
    end

    # GET /events/:id/accesspoints/live_consumption.json — per check-in point /
    # session consumption metrics (reserved, live viewers, replays, avg time…).
    #   type: "session" (default) or "meeting"
    def accesspoints_live_consumption(event_id, type: "session", page: 1)
      params = { "page" => page }
      params["type"] = type if type
      get("/events/#{event_id}/accesspoints/live_consumption.json", params)
    end

    # POST /events/:id/guests.json — register a participant.
    # `attrs` is a hash of guest fields (email, first_name, last_name,
    # guest_category_id, company_name, position, phone_number, uid, …).
    def create_guest(event_id, attrs)
      post("/events/#{event_id}/guests.json", attrs)
    end

    private

    def get(path, params = {})
      uri = build_uri(path, params)
      request(Net::HTTP::Get.new(uri), uri)
    end

    def post(path, body)
      uri = build_uri(path)
      req = Net::HTTP::Post.new(uri)
      req["Content-Type"] = "application/json"
      req.body = JSON.generate(body)
      request(req, uri)
    end

    def build_uri(path, params = {})
      uri = URI.join(@base_url + "/", path.sub(%r{\A/}, ""))
      query = params.merge("auth_token" => @auth_token)
      uri.query = encode_query(query)
      uri
    end

    # Encode params, repeating keys for array values (e.g. category[]=a&category[]=b).
    def encode_query(params)
      params.flat_map do |k, v|
        if v.is_a?(Array)
          v.map { |item| "#{URI.encode_www_form_component(k)}=#{URI.encode_www_form_component(item.to_s)}" }
        else
          "#{URI.encode_www_form_component(k)}=#{URI.encode_www_form_component(v.to_s)}"
        end
      end.join("&")
    end

    def request(req, uri)
      http = Net::HTTP.new(uri.host, uri.port)
      http.use_ssl = (uri.scheme == "https")
      http.open_timeout = @open_timeout
      http.read_timeout = @read_timeout

      res = http.request(req)
      body = res.body.to_s

      unless res.is_a?(Net::HTTPSuccess)
        raise Error.new("Eventmaker API #{res.code} on #{redacted(uri)}: #{body[0, 500]}",
                        status: res.code.to_i, body: body)
      end

      body.empty? ? nil : JSON.parse(body)
    rescue JSON::ParserError => e
      raise Error.new("Invalid JSON from #{redacted(uri)}: #{e.message}", body: body)
    end

    def redacted(uri)
      "#{uri.scheme}://#{uri.host}#{uri.path}"
    end
  end
end
