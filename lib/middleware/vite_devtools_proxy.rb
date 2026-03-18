# frozen_string_literal: true

require "net/http"

class ViteDevtoolsProxy
  PATH = "/.well-known/appspecific/com.chrome.devtools.json"
  VITE_PORT = 3036

  def initialize(app)
    @app = app
  end

  def call(env)
    return @app.call(env) unless env["PATH_INFO"] == PATH

    response = Net::HTTP.get_response(URI("http://localhost:#{VITE_PORT}#{PATH}"))
    [response.code.to_i, { "content-type" => response["content-type"].to_s }, [response.body]]
  rescue Errno::ECONNREFUSED
    [404, {}, [""]]
  end
end
