# frozen_string_literal: true

module Dispatcher
  module Channels
    class Webhook
      def initialize(delivery)
        @delivery = delivery
      end

      def deliver!
        hook = delivery.target
        return unless hook&.active?

        payload = build_payload(hook)
        return unless payload

        send_request(hook, payload)
      end

      private

      attr_reader :delivery

      def event_key
        delivery.notify_event.event_key
      end

      def subject
        delivery.notify_event.subject
      end

      # ── Payload construction ─────────────────────────────────────────────

      def build_payload(hook)
        raw = Dispatcher::Webhooks::Dispatch.build_for_event_key(
          event_key,
          subject,
          delivery.payload.merge(version: hook.get_version)
        )
        return unless raw

        raw = Dispatcher::Webhooks::Dispatch.filter_webhook_data(raw, event_key, hook.url) if hook.latest_version?
        append_env_data(hook, raw)
      rescue => e
        Gitskiff::AppLogger.error "Dispatcher::Channels::Webhook#build_payload failed for #{event_key}: #{e.message}"
        nil
      end

      def append_env_data(hook, payload)
        timestamp   = DateTime.current.strftime("%Q")
        signed      = hook.sign_data(timestamp)
        hook_url    = resolve_hook_url(hook)

        if hook.json_format?
          payload.merge(
            hook_name:  event_key,
            hook_id:    hook.id,
            hook_url:,
            password:   hook.password_type? ? hook.password.to_s : "",
            timestamp:  signed[:timestamp],
            sign:       signed[:sign] || ""
          )
        else
          {
            hook: {
              password:   hook.password,
              hook_name:  event_key,
              push_data:  payload,
              timestamp:  signed[:timestamp],
              sign:       signed[:sign] || ""
            }.to_json
          }
        end
      rescue => e
        Gitskiff::AppLogger.error "Dispatcher::Channels::Webhook#append_env_data failed: #{e.message}"
        payload
      end

      def resolve_hook_url(hook)
        if hook.repo
          Gitskiff::Routes.url_helpers.edit_repo_hook_url(
            hook.repo, hook, host: Gitskiff.config.gitskiff.host
          )
        end
      rescue
        nil
      end

      # ── HTTP dispatch ────────────────────────────────────────────────────

      def send_request(hook, payload)
        timestamp   = DateTime.current.strftime("%Q")
        request_url = hook.sign_url(timestamp) || hook.url

        case Gitskiff::SsrfBlackwhiteFilter.new(request_url).check(ssrf_scope(hook))
        when :pass
          enqueue_request(hook, request_url, payload, timestamp)
        when :ok
          unless Gitskiff::UrlBlocker.blocked_url?(
            request_url,
            schemes:             %w[http https],
            allow_localhost:     false,
            allow_local_network: false
          )
            enqueue_request(hook, request_url, payload, timestamp)
          end
        end
        # :deny → do nothing
      end

      def enqueue_request(hook, request_url, payload, timestamp)
        Http::RequestJob.perform_later(
          url:     request_url,
          method:  "POST",
          payload: payload,
          headers: build_headers(hook, timestamp),
          response_opts: {
            class: hook.class.name,
            id:    hook.id,
            notify_delivery_id: delivery.id
          }
        )
      end

      def build_headers(hook, timestamp)
        headers = {
          "Content-Type"        => hook.json_format? ? "application/json" : "application/x-www-form-urlencoded",
          "X-Gitskiff-Token"    => hook.hook_header_token(timestamp),
          "X-Gitskiff-Timestamp"=> timestamp,
          "X-Gitskiff-Ping"     => "false",
          "X-Gitskiff-Event"    => event_key
        }
        headers["Authorization"] = hook.hook_header_authorization if hook.aksk_rsa_type?
        headers
      end

      def ssrf_scope(hook)
        case hook.class.name.underscore
        when "team_hook", "hook_service"  then { scope_type: :team, scope_id: hook.team_id }
        when "repo_hook", "web_hook_service" then { scope_type: :repo, scope_id: hook.repo_id }
        else { scope_type: "*", scope_id: "*" }
        end
      end
    end
  end
end
