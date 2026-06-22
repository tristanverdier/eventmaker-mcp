# frozen_string_literal: true

require "json"
require_relative "client"
require_relative "tools"

module Eventmaker
  # Minimal MCP server speaking JSON-RPC 2.0 over stdio (newline-delimited),
  # which is the transport Claude Desktop / Claude Code use for local servers.
  #
  # Implements: initialize, tools/list, tools/call, ping. Notifications are
  # accepted and ignored. Logs go to stderr only (stdout is the protocol wire).
  class McpServer
    PROTOCOL_VERSION = "2025-06-18"
    SERVER_INFO = { name: "eventmaker-mcp", version: "1.0.0" }.freeze

    def initialize(client:, input: $stdin, output: $stdout, logger: $stderr)
      @tools = Tools.new(client)
      @input = input
      @output = output
      @logger = logger
    end

    def run
      @input.each_line do |line|
        line = line.strip
        next if line.empty?

        message = parse(line) or next
        handle(message)
      end
    end

    private

    def parse(line)
      JSON.parse(line)
    rescue JSON::ParserError => e
      log("JSON parse error: #{e.message}")
      send_error(nil, -32_700, "Parse error")
      nil
    end

    def handle(message)
      id = message["id"]
      method = message["method"]

      # Notifications (no id) require no response.
      return if id.nil? && method.to_s.start_with?("notifications/")

      case method
      when "initialize"   then reply(id, initialize_result(message))
      when "ping"         then reply(id, {})
      when "tools/list"   then reply(id, { tools: @tools.definitions })
      when "tools/call"   then handle_tool_call(id, message["params"] || {})
      else
        return if id.nil? # unknown notification
        send_error(id, -32_601, "Method not found: #{method}")
      end
    rescue => e
      log("Unhandled error: #{e.class}: #{e.message}")
      send_error(id, -32_603, "Internal error: #{e.message}") unless id.nil?
    end

    def initialize_result(message)
      requested = message.dig("params", "protocolVersion")
      {
        protocolVersion: requested || PROTOCOL_VERSION,
        capabilities: { tools: {} },
        serverInfo: SERVER_INFO
      }
    end

    def handle_tool_call(id, params)
      name = params["name"]
      args = params["arguments"] || {}
      result = @tools.call(name, args)
      reply(id, {
        content: [{ type: "text", text: JSON.pretty_generate(result) }],
        isError: false
      })
    rescue Eventmaker::Client::Error, ArgumentError => e
      log("Tool error (#{name}): #{e.message}")
      reply(id, {
        content: [{ type: "text", text: "Erreur: #{e.message}" }],
        isError: true
      })
    end

    def reply(id, result)
      write({ jsonrpc: "2.0", id: id, result: result })
    end

    def send_error(id, code, message)
      write({ jsonrpc: "2.0", id: id, error: { code: code, message: message } })
    end

    def write(payload)
      @output.puts(JSON.generate(payload))
      @output.flush
    end

    def log(msg)
      @logger.puts("[eventmaker-mcp] #{msg}")
      @logger.flush
    rescue StandardError
      # never let logging break the server
    end
  end
end
