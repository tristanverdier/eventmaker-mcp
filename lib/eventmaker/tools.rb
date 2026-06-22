# frozen_string_literal: true

require_relative "client"

module Eventmaker
  # Tool implementations + JSON Schemas exposed over MCP.
  #
  # Each tool returns a Ruby value (Hash/Array/String) that the server
  # serializes into the MCP text content block.
  class Tools
    def initialize(client)
      @client = client
    end

    # --- Schema definitions (advertised via tools/list) ----------------------

    def definitions
      [
        {
          name: "list_events",
          description: "Liste les évènements Eventmaker accessibles avec le jeton. " \
                       "Renvoie pour chacun: id, titre, dates, nombre d'inscrits (guest_count) " \
                       "et de check-ins (check_in_count).",
          inputSchema: { type: "object", properties: {}, additionalProperties: false }
        },
        {
          name: "get_event_stats",
          description: "Statistiques globales d'un évènement: nombre d'inscrits, de check-ins, " \
                       "d'emails envoyés, de signatures, dates de début/fin.",
          inputSchema: {
            type: "object",
            properties: {
              event_id: { type: "string", description: "Identifiant de l'évènement (_id)." }
            },
            required: ["event_id"],
            additionalProperties: false
          }
        },
        {
          name: "count_registrations",
          description: "Compte les inscrits d'un évènement, avec filtres de date d'inscription " \
                       "optionnels (avant / après) et regroupement optionnel. " \
                       "Idéal pour: 'combien d'inscrits ?', 'combien avant le 15/06 ?', " \
                       "'combien entre deux dates ?', 'répartition par catégorie/population'.",
          inputSchema: {
            type: "object",
            properties: {
              event_id: { type: "string", description: "Identifiant de l'évènement (_id)." },
              registered_after: {
                type: "string",
                description: "Ne compter que les inscriptions APRÈS cette date (YYYY-MM-DD)."
              },
              registered_before: {
                type: "string",
                description: "Ne compter que les inscriptions AVANT cette date (YYYY-MM-DD)."
              },
              group_by: {
                type: "string",
                description: "Champ de regroupement optionnel: guest_category_id, population, " \
                             "payment_status, label_ids. Si absent, renvoie un total global.",
                enum: %w[guest_category_id population payment_status label_ids]
              },
              extra_query: {
                type: "string",
                description: "Filtres bruts additionnels au format Eventmaker " \
                             "(tokens 'clef:valeur' séparés par des espaces), concaténés au filtre de date."
              }
            },
            required: ["event_id"],
            additionalProperties: false
          }
        },
        {
          name: "list_guest_categories",
          description: "Liste les catégories de participants d'un évènement (id + nom). " \
                       "Utile pour obtenir un guest_category_id avant d'inscrire quelqu'un.",
          inputSchema: {
            type: "object",
            properties: {
              event_id: { type: "string", description: "Identifiant de l'évènement (_id)." }
            },
            required: ["event_id"],
            additionalProperties: false
          }
        },
        {
          name: "list_guests",
          description: "Liste paginée des participants d'un évènement (500 par page), " \
                       "avec recherche plein-texte et filtre par catégorie optionnels.",
          inputSchema: {
            type: "object",
            properties: {
              event_id: { type: "string", description: "Identifiant de l'évènement (_id)." },
              page: { type: "integer", description: "Numéro de page (commence à 1).", default: 1 },
              search: { type: "string", description: "Recherche plein-texte (nom, email…)." },
              category_ids: {
                type: "array", items: { type: "string" },
                description: "Filtrer sur ces guest_category_id."
              }
            },
            required: ["event_id"],
            additionalProperties: false
          }
        },
        {
          name: "register_guest",
          description: "Inscrit (crée) un participant à un évènement. " \
                       "email, first_name, last_name et guest_category_id sont recommandés.",
          inputSchema: {
            type: "object",
            properties: {
              event_id: { type: "string", description: "Identifiant de l'évènement (_id)." },
              email: { type: "string" },
              first_name: { type: "string" },
              last_name: { type: "string" },
              guest_category_id: {
                type: "string",
                description: "Catégorie du participant (voir list_guest_categories)."
              },
              company_name: { type: "string" },
              position: { type: "string" },
              phone_number: { type: "string" },
              uid: { type: "string", description: "Identifiant externe personnalisé." },
              guest_metadata: {
                type: "object",
                description: "Champs personnalisés clef/valeur additionnels."
              }
            },
            required: ["event_id"],
            additionalProperties: false
          }
        }
      ]
    end

    # --- Dispatch ------------------------------------------------------------

    def call(name, args)
      args ||= {}
      case name
      when "list_events"          then list_events
      when "get_event_stats"      then get_event_stats(args)
      when "count_registrations"  then count_registrations(args)
      when "list_guest_categories" then list_guest_categories(args)
      when "list_guests"          then list_guests(args)
      when "register_guest"       then register_guest(args)
      else
        raise ArgumentError, "Tool inconnu: #{name}"
      end
    end

    private

    def list_events
      events = Array(@client.list_events)
      events.map do |e|
        {
          id: e["_id"],
          title: e["title"],
          start_date: e["start_date"],
          end_date: e["end_date"],
          guest_count: e["guest_count"],
          check_in_count: e["check_in_count"]
        }
      end
    end

    def get_event_stats(args)
      e = @client.get_event(fetch!(args, "event_id"))
      {
        id: e["_id"],
        title: e["title"],
        start_date: e["start_date"],
        end_date: e["end_date"],
        guest_count: e["guest_count"],
        check_in_count: e["check_in_count"],
        email_count: e["email_count"],
        signature_count: e["signature_count"]
      }
    end

    def count_registrations(args)
      event_id = fetch!(args, "event_id")
      q = build_query(args)
      field = args["group_by"]

      rows = Array(@client.guests_statistics(event_id, stat_types: "count", field: field, q: q))
      total = rows.sum { |r| (r["count"] || 0).to_i }

      result = {
        event_id: event_id,
        total: total,
        filters: {
          registered_after: args["registered_after"],
          registered_before: args["registered_before"],
          extra_query: args["extra_query"]
        }.reject { |_, v| v.nil? }
      }
      result[:query] = q unless q.nil?
      if field
        result[:group_by] = field
        result[:breakdown] = rows.map { |r| { value: r["_id"], count: r["count"] } }
      end
      result
    end

    def list_guest_categories(args)
      cats = Array(@client.list_guest_categories(fetch!(args, "event_id")))
      cats.map { |c| { id: c["_id"], name: c["name"] } }
    end

    def list_guests(args)
      event_id = fetch!(args, "event_id")
      guests = Array(@client.list_guests(
        event_id,
        page: args["page"] || 1,
        search: args["search"],
        category_ids: args["category_ids"]
      ))
      {
        page: args["page"] || 1,
        count_on_page: guests.size,
        guests: guests.map do |g|
          {
            id: g["_id"], email: g["email"],
            first_name: g["first_name"], last_name: g["last_name"],
            guest_category_id: g["guest_category_id"],
            rsvp_status: g["rsvp_status"], created_at: g["created_at"]
          }
        end
      }
    end

    def register_guest(args)
      event_id = fetch!(args, "event_id")
      attrs = args.reject { |k, _| k == "event_id" }
      created = @client.create_guest(event_id, attrs)
      { created: true, guest: created }
    end

    # Turn registered_after/before + extra_query into the Eventmaker `q` string.
    def build_query(args)
      tokens = []
      tokens << "registered_after:#{args['registered_after']}" if present?(args["registered_after"])
      tokens << "registered_before:#{args['registered_before']}" if present?(args["registered_before"])
      tokens << args["extra_query"].to_s.strip if present?(args["extra_query"])
      tokens.empty? ? nil : tokens.join(" ")
    end

    def present?(v)
      !v.nil? && !v.to_s.strip.empty?
    end

    def fetch!(args, key)
      v = args[key]
      raise ArgumentError, "Paramètre requis manquant: #{key}" if v.nil? || v.to_s.empty?
      v
    end
  end
end
