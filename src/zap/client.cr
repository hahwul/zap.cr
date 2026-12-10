module Zap
  class Error < Exception; end

  # Raised by the `Zap::Scan` workflows when a scan does not finish within the
  # `timeout` the caller asked for. Distinct from the transport-level read
  # timeout, which surfaces as a plain `Zap::Error` ("Network error"): this one
  # means the daemon kept answering, the scan just never reached 100%.
  class TimeoutError < Error; end

  # Raised when ZAP returns a non-2xx response. The exception message
  # deliberately contains only the status code and request path — never
  # the response body. ZAP error bodies frequently echo the offending
  # request parameters, which on calls like
  # `Api::Network.set_proxy_chain_password` or
  # `Api::Network.add_pkcs12_client_certificate` would otherwise embed a
  # secret into any log line that prints the exception.
  #
  # Callers that need the body (e.g. for diagnostics in a controlled
  # environment) can read it from `#body`. Treat that string as
  # potentially containing secrets that the caller passed in.
  #
  # A failed JSON view or action replies 400 (500 for `internal_error`) with
  # ZAP's error JSON, `{"code": ..., "message": ...}` (`ApiException#toJSON`).
  # `#code` and `#api_message` hold those two fields, parsed from the full
  # body; both are nil when the body is not that JSON. From ZAP itself
  # neither echoes request parameters: `code` is one of its fixed error
  # codes (`does_not_exist`, `missing_parameter`, ...) and `message` that
  # code's fixed text. Anything else in front of the daemon (a proxy) that
  # answers in the same shape gets its fields copied as they are.
  class HttpError < Error
    getter status_code : Int32
    getter path : String?
    getter body : String?
    getter code : String?
    getter api_message : String?

    def initialize(@status_code : Int32, @path : String? = nil, @body : String? = nil, @code : String? = nil, @api_message : String? = nil)
      msg = String.build do |io|
        io << "HTTP " << @status_code
        if p = @path
          io << " for " << p
        end
      end
      super(msg)
    end
  end

  # Raised when ZAP answers with its error JSON (`{"code": ..., "message":
  # ...}`) on a successful HTTP status. Core and exim `other` endpoints do
  # this: `CoreAPI#handleApiOther` catches its own `ApiException` and replies
  # 200, so without this check `#request_other` would hand the error back as
  # if it were the requested HAR / report / file. `#code` is ZAP's error code
  # (`does_not_exist`, `illegal_parameter`, ...) and `#api_message` its
  # `message`. Like `HttpError`, the message leaves out the body; read
  # `#body` for ZAP's full reply.
  class ApiError < Error
    getter code : String
    getter path : String?
    getter body : String?
    getter api_message : String?

    def initialize(@code : String, @path : String? = nil, @body : String? = nil, @api_message : String? = nil)
      super(@path ? "ZAP API error #{@code} for #{@path}" : "ZAP API error #{@code}")
    end
  end

  class Client
    # `base_url` and the timeouts are read-only: the shared `HTTP::Client`
    # (`@http`) is memoized from them on first use, so mutating them after
    # construction would silently have no effect. Build a new `Client` if you
    # need a different daemon URL or timeouts. `api_key` stays mutable because
    # it is read per request and does not feed the memoized connection.
    getter base_url : String
    property api_key : String
    getter connect_timeout : Time::Span
    getter read_timeout : Time::Span

    @http : HTTP::Client?
    # Path prefix taken from `base_url`, resolved alongside `@http`. Empty for
    # the usual root-mounted daemon.
    @base_path : String = ""
    # Serializes request execution through the shared `HTTP::Client`. Crystal's
    # HTTP::Client is not safe for overlapping use from multiple fibers, and a
    # single memoized instance is shared by every API component, so concurrent
    # component calls / concurrent scans could otherwise interleave on the wire
    # and corrupt responses. Single-fiber behavior is unchanged.
    @request_mutex = Mutex.new

    # Daemon URL used when neither an argument nor `ZAP_URL` supplies one.
    DEFAULT_BASE_URL = "http://localhost:8080"

    # `base_url` / `api_key` default to `nil`, meaning "not supplied" — that is
    # the only state in which the `ZAP_URL` / `ZAP_API_KEY` environment
    # fallbacks apply. Passing a value always wins, even when it happens to
    # equal the built-in default.
    def initialize(
      base_url : String? = nil,
      api_key : String? = nil,
      @connect_timeout : Time::Span = 30.seconds,
      @read_timeout : Time::Span = 300.seconds,
    )
      # ENV fallback: when an explicit value is not supplied, fall back to
      # ZAP_URL / ZAP_API_KEY so the daemon location can be configured from the
      # environment (as documented in the README). An env var set to the empty
      # string counts as unset.
      @base_url = base_url || env_value("ZAP_URL") || DEFAULT_BASE_URL
      @api_key = api_key || env_value("ZAP_API_KEY") || ""
    end

    private def env_value(name : String) : String?
      value = ENV[name]?
      value unless value.nil? || value.empty?
    end

    # API components (lazily cached)
    macro api_component(name, type)
      @_{{ name.id }} : {{ type }}?

      def {{ name.id }} : {{ type }}
        @_{{ name.id }} ||= {{ type }}.new(self)
      end
    end

    api_component core, Api::Core
    api_component spider, Api::Spider
    api_component ajax_spider, Api::AjaxSpider
    api_component ascan, Api::Ascan
    api_component pscan, Api::Pscan
    api_component alert, Api::Alert
    api_component alert_filter, Api::AlertFilter
    api_component context, Api::Context
    api_component authentication, Api::Authentication
    api_component authorization, Api::Authorization
    api_component forced_user, Api::ForcedUser
    api_component http_sessions, Api::HttpSessions
    api_component users, Api::Users
    api_component script, Api::Script
    api_component network, Api::Network
    api_component openapi, Api::OpenApi
    api_component stats, Api::Stats
    api_component session_management, Api::SessionManagement
    api_component autoupdate, Api::Autoupdate
    api_component selenium, Api::Selenium
    api_component replacer, Api::Replacer
    api_component reveal, Api::Reveal
    api_component params, Api::Params
    api_component acsrf, Api::Acsrf
    api_component access_control, Api::AccessControl
    api_component automation, Api::Automation
    api_component breakpoints, Api::Breakpoints
    api_component websocket, Api::Websocket
    api_component search, Api::Search
    api_component graphql, Api::Graphql
    api_component soap, Api::Soap
    api_component reports, Api::Reports
    api_component exim, Api::Exim
    api_component client, Api::Client
    api_component client_spider, Api::ClientSpider
    api_component custom_payloads, Api::CustomPayloads
    api_component hud, Api::Hud
    api_component local_proxies, Api::LocalProxies
    api_component oast, Api::Oast
    api_component param_digger, Api::ParamDigger
    api_component pnh, Api::Pnh
    api_component postman, Api::Postman
    api_component retest, Api::Retest
    api_component revisit, Api::Revisit
    api_component rule_config, Api::RuleConfig
    api_component wappalyzer, Api::Wappalyzer
    api_component dev, Api::Dev
    api_component keyboard, Api::Keyboard
    api_component quickstartlaunch, Api::Quickstartlaunch

    # Convenience scanning
    def scan : Scan
      Scan.new(self)
    end

    # `Reference#inspect` and `#pretty_print` dump every instance variable,
    # `@api_key` included, and every API component (`client.core`, ...) and
    # `Zap::Scan` embed the client, so `p client.spider` or a failed spec
    # expectation would print the key. Show the key, and any credentials in
    # the `base_url` userinfo, only as filtered.
    def inspect(io : IO) : Nil
      io << "#<" << self.class.name << ":0x"
      object_id.to_s(io, 16)
      io << " @base_url=" << filtered_base_url.inspect
      io << " @api_key=" << (@api_key.empty? ? %("") : "[FILTERED]")
      io << " @connect_timeout=" << @connect_timeout << " @read_timeout=" << @read_timeout << '>'
    end

    private def filtered_base_url : String
      uri = URI.parse(@base_url)
      return "[INVALID URL]" if uri.host.try(&.includes?('@'))
      return @base_url unless uri.user || uri.password
      uri.user = "FILTERED"
      uri.password = nil
      uri.to_s
    rescue URI::Error | OverflowError
      "[INVALID URL]"
    end

    def pretty_print(pp) : Nil
      pp.text(inspect)
    end

    # Close the underlying HTTP connection and release resources.
    #
    # Serialized through the same mutex as `#perform_request`: without it,
    # closing from one fiber could tear down the socket while another fiber was
    # mid-request on it, surfacing as a spurious `IO::Error` or a truncated
    # response. Waiting for the in-flight request to finish costs nothing in
    # the common single-fiber case.
    #
    # Closing is idempotent, and the client stays usable afterwards — the next
    # request lazily reconnects.
    def close
      @request_mutex.synchronize do
        @http.try(&.close)
        @http = nil
      end
    end

    # Use `post: true` to send parameters as form data in the request body.
    def request(path : String, params : Hash(String, String) = {} of String => String, *, post : Bool = false) : JSON::Any
      response = perform_request(path, params, post)
      body = response.body
      unless body.valid_encoding?
        raise Zap::Error.new("Invalid JSON response from #{path}: body is not valid UTF-8")
      end
      begin
        JSON.parse(body)
      rescue ex : JSON::ParseException
        raise Zap::Error.new("Invalid JSON response from #{path}: #{ex.message}")
      end
    end

    # `post: true` sends `params` as an `application/x-www-form-urlencoded`
    # body instead of a query string, for endpoints ZAP only accepts over POST
    # (`core/other/fileUpload`).
    def request_other(path : String, params : Hash(String, String) = {} of String => String, *, post : Bool = false) : String
      response = perform_request(path, params, post)
      body = response.body
      if error = api_error(response, body)
        raise Zap::ApiError.new(error[:code], path, body, error[:message])
      end
      body
    end

    # ZAP's error `{code, message}` when `body` is exactly ZAP's error JSON
    # (`code`, `message` and an optional `detail`, served as JSON), else nil.
    # Real content (HAR, JSON report) never has that shape, and
    # `fileDownload` serves files without a content type, so a file cannot be
    # mistaken for an error.
    private def api_error(response : HTTP::Client::Response, body : String) : {code: String, message: String}?
      return unless response.mime_type.try(&.media_type) == "application/json"
      # Avoid parsing large JSON exports when the first key rules out an error.
      return unless body.valid_encoding? && body.matches?(/\A\s*\{\s*"(?:code|message|detail)"/)
      hash = (JSON.parse(body).as_h? rescue nil) || return
      return unless hash.keys.all? { |key| {"code", "message", "detail"}.includes?(key) }
      code = hash["code"]?.try(&.as_s?)
      message = hash["message"]?.try(&.as_s?)
      {code: code, message: message} if code && message
    end

    private def perform_request(path : String, params : Hash(String, String), post : Bool = false) : HTTP::Client::Response
      query = URI::Params.encode(params)
      headers = api_key_headers(params)

      # Serialize use of the shared HTTP::Client. Crystal's HTTP::Client cannot
      # be used from multiple fibers concurrently, and the same memoized
      # instance backs every API component, so concurrent calls would otherwise
      # interleave requests/responses on one connection. The mutex also guards
      # the lazy construction of `@http`, preventing a race that builds two
      # clients. For the common single-fiber case this is an uncontended lock.
      response = @request_mutex.synchronize do
        # `http_client` also resolves `@base_path`, so it has to run first.
        client = http_client
        request_path = "#{@base_path}#{path}"
        begin
          if post
            client.post(request_path, headers, form: query)
          else
            # Crystal can replay GET on a reused connection after an EOF.
            # ZAP accepts state-changing requests over GET, including OTHER endpoints.
            client.close if path.includes?("/action/") || path.includes?("/other/")
            client.get(query.empty? ? request_path : "#{request_path}?#{query}", headers)
          end
        rescue ex
          # Any failure here leaves the keep-alive connection in an unknown
          # state. After a read timeout the daemon still answers the abandoned
          # request, and that late response would be read as the reply to the
          # *next* call. Drop the connection so the next request reconnects.
          @http = nil
          client.close rescue nil
          # Socket / timeout failures (IO::Error), TLS handshake failures
          # (OpenSSL::Error, which is not an IO::Error) and a malformed HTTP
          # response (plain Exception / ArgumentError from the response
          # parser) are all surfaced as the library's error type.
          # ZAP answers a wrong or missing API key by closing the connection
          # without a reply (`BAD_API_KEY` "fails silently" in ZAP's API.java),
          # which Crystal reports as an unexpected end of response.
          hint = ex.is_a?(IO::EOFError) ? " (ZAP closes the connection without replying when, for example, the API key is wrong or missing)" : ""
          raise Zap::Error.new("Network error: #{ex.message}#{hint}")
        end
      end

      unless response.success?
        # The body may echo the request parameters — including any secret
        # the caller just sent (proxy passwords, client-cert PKCS#12
        # passphrases, etc). Stash it on the exception (truncated) so a
        # caller that explicitly inspects `#body` can still debug, but
        # keep it out of the exception message which is what loggers
        # typically print.
        body = response.body
        truncated_body = body.size > 500 ? "#{body[0, 500]}... (truncated)" : body
        error = api_error(response, body)
        raise Zap::HttpError.new(response.status_code, path, truncated_body, error.try(&.[:code]), error.try(&.[:message]))
      end

      response
    end

    # The headers to send the configured API key in, or `nil` when there is
    # nothing to send.
    #
    # ZAP accepts the key either as an `apikey` query parameter or as an
    # `X-ZAP-API-Key` request header, and checks the header first (see ZAP's
    # `API#hasValidKey`). The header is used because a query string is the one
    # place the key gets *persisted*: ZAP records the request URL in its own
    # log and site tree, and any reverse proxy in front of the daemon writes it
    # to an access log — so `?apikey=...` leaves the secret in plain text in
    # several files. A header is not logged by any of them.
    #
    # `params` is never modified: `#request` / `#request_other` are public, so
    # the hash can belong to the caller, and writing the API key into it would
    # both leak the secret into a structure the caller may log or reuse and
    # make a second call with a different `api_key` send the stale one. An
    # `apikey` the caller put in `params` explicitly is left alone and no
    # header is added, so a daemon behind something that strips unknown headers
    # can still be reached with the query form.
    private def api_key_headers(params : Hash(String, String)) : HTTP::Headers?
      return if @api_key.empty? || params.has_key?("apikey")
      # A header value cannot hold control characters, so a key read with its
      # trailing newline (`File.read`) would make `HTTP::Headers#[]=` raise a
      # bare ArgumentError. `add?` checks instead; the message omits the key.
      headers = HTTP::Headers.new
      headers.add?("X-ZAP-API-Key", @api_key) || raise Zap::Error.new("Invalid api_key: contains a character not allowed in an HTTP header")
      headers
    end

    private def http_client : HTTP::Client
      @http ||= begin
        # A malformed `base_url` makes URI.parse raise URI::Error, or makes
        # HTTP::Client.new raise ArgumentError ("Missing scheme") when the URI
        # lacks a usable scheme/host. Convert both into the library's error
        # type so callers see a clear, typed failure instead of a bare
        # ArgumentError/URI::Error.
        begin
          uri = URI.parse(@base_url)
          if uri.host.try(&.includes?('@'))
            raise Zap::Error.new("Invalid base_url: encode @ in userinfo as %40")
          end
          client = HTTP::Client.new(uri)
        rescue URI::Error | ArgumentError | OverflowError
          raise Zap::Error.new("Invalid base_url: expected an HTTP(S) endpoint")
        end
        # `HTTP::Client.new(uri)` keeps only scheme/host/port — the URI's path
        # is discarded. A `base_url` that mounts ZAP under a prefix (say
        # `https://ci.example/zap`, a common reverse-proxy setup) would
        # therefore send every request to `/JSON/...` at the server root and
        # get an unexplained 404. Remember the prefix and re-apply it to each
        # request path. Endpoint paths always start with "/", so a trailing
        # slash on the prefix is dropped to avoid an empty "//" segment.
        @base_path = uri.path.chomp("/")
        client.connect_timeout = @connect_timeout
        client.read_timeout = @read_timeout
        client
      end
    end
  end
end
