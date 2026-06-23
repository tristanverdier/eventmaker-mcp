# Eventmaker MCP

Serveur **MCP** (Model Context Protocol) en Ruby, client de l'API Eventmaker.
Il permet à un assistant (Claude Desktop, Claude Code…) d'**inscrire des
participants** et de **consulter les statistiques** d'un évènement : nombre
d'inscrits, inscrits avant / après une date, entre deux dates, répartition par
catégorie ou population, check-ins, etc.

> Un serveur MCP est un simple process JSON-RPC sur stdio — pas une application
> web. Ce projet est donc en **Ruby pur (bibliothèque standard uniquement)**,
> sans Rails ni aucune gem runtime. Compatible Ruby ≥ 2.6.

## Installation

Aucune dépendance à installer. Il suffit de Ruby.

```bash
cp .env.example .env
# puis renseigner EVENTMAKER_AUTH_TOKEN dans .env
```

Le jeton d'API se trouve dans Eventmaker (profil utilisateur → jeton d'API).

## Lancer / tester en local

```bash
EVENTMAKER_AUTH_TOKEN=xxxxx bin/eventmaker-mcp
```

Le serveur lit des messages JSON-RPC sur stdin et répond sur stdout. Exemple :

```bash
printf '%s\n' \
  '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{}}}' \
  '{"jsonrpc":"2.0","id":2,"method":"tools/list"}' \
  | EVENTMAKER_AUTH_TOKEN=xxxxx ruby bin/eventmaker-mcp
```

## Brancher dans Claude

### Claude Code (CLI)

```bash
claude mcp add eventmaker \
  --env EVENTMAKER_AUTH_TOKEN=votre_jeton \
  -- ruby /Users/tristanverdier/dev/eventmaker/bin/eventmaker-mcp
```

Ou, par projet, copier `.mcp.json.example` vers `.mcp.json` (et y mettre le jeton).

### Claude Desktop

Dans `claude_desktop_config.json` :

```json
{
  "mcpServers": {
    "eventmaker": {
      "command": "ruby",
      "args": ["/Users/tristanverdier/dev/eventmaker/bin/eventmaker-mcp"],
      "env": { "EVENTMAKER_AUTH_TOKEN": "votre_jeton" }
    }
  }
}
```

## Outils exposés

| Outil | Description |
|-------|-------------|
| `list_events` | Liste les évènements (id, titre, dates, `guest_count`, `check_in_count`). |
| `get_event_stats` | Stats globales d'un évènement (inscrits, check-ins, emails, signatures). |
| `count_registrations` | **Compte les inscrits** avec filtres de date (`registered_after`, `registered_before`) et regroupement optionnel (`group_by`). |
| `list_guest_categories` | Catégories de participants (id + nom). |
| `list_guests` | Liste paginée des participants (recherche, filtre catégorie). |
| `register_guest` | **Inscrit** un participant (email, prénom, nom, catégorie…). |
| `attendance_by_field` | **Fréquentation selon un champ** : inscrits regroupés par n'importe quel champ (catégorie, population, RSVP, champ perso), filtres de date. |
| `list_checkin_points` | Liste les points de check-in / sessions (accesspoints) : id, nom, type, capacité. |
| `attendance_by_checkin_point` | **Fréquentation par point de check-in** : acceptés (et refusés en option) par point, filtres de date. |
| `checkin_point_consumption` | **Sessions virtuelles** : réservés, spectateurs live, vues replay, temps moyen, messages de chat, durée. |

### Exemples de questions naturelles

- « Combien d'inscrits à l'évènement X ? » → `count_registrations`
- « Combien se sont inscrits avant le 15 juin ? » → `count_registrations(registered_before: "2026-06-15")`
- « Combien entre le 1er et le 15 juin, par population ? » → `count_registrations(registered_after, registered_before, group_by: "population")`
- « Inscris Jean Dupont (jean@x.fr) dans la catégorie Clients » → `list_guest_categories` puis `register_guest`
- « Top 10 des entreprises des inscrits » → `attendance_by_field(field: "company_name", top: 10)`
  (un seul appel à l'API de stats — pas de parcours de la liste des participants ;
  noms normalisés en minuscules côté API, et `limit` à monter pour les champs à forte cardinalité)

## API Eventmaker utilisée

Base : `https://app.eventmaker.io/api/v1` — authentification par
`?auth_token=…` (paramètre d'URL).

| Endpoint | Usage |
|----------|-------|
| `GET /events.json` | Liste des évènements |
| `GET /events/:id.json` | Détail + compteurs (`guest_count`, `check_in_count`, `email_count`…) |
| `GET /events/:id/guests/statistics.json` | **Agrégations** (c'est l'API derrière l'écran « Rapports »). Params clés : `stat_types=count`, `field=<regroupement>`, `q=<filtres>`. |
| `GET /events/:id/guest_categories.json` | Catégories |
| `GET /events/:id/guests.json?page=N` | Liste paginée (500/page) |
| `POST /events/:id/guests.json` | Inscription d'un participant |
| `GET /events/:id/accesspoints.json` | Liste des points de check-in / sessions |
| `GET /events/:id/accesspoints/live_consumption.json?type=session` | Consommation par session (réservés, live, replay, temps moyen…) |

**Fréquentation par point de check-in** : on compte via `guests/statistics.json`
avec `q=accepted_at:"<accesspoint_id>"` (acceptés) ou `rejected_at:"<id>"` (refusés),
pour chaque accesspoint.

### Le paramètre `q` (filtres de `guests/statistics.json`)

`q` est une liste de tokens `clef:valeur` séparés par des espaces, identiques au
moteur de recherche des participants. Filtres de date d'inscription :

```
registered_after:2026-06-01 registered_before:2026-06-15
```

Champs de regroupement (`field`) testés : `guest_category_id`, `population`,
`payment_status`, `label_ids`.

## Architecture

```
bin/eventmaker-mcp           # point d'entrée (charge .env, démarre le serveur)
lib/eventmaker/client.rb     # client HTTP de l'API Eventmaker
lib/eventmaker/tools.rb      # définitions + implémentations des outils MCP
lib/eventmaker/mcp_server.rb # boucle JSON-RPC stdio (MCP)
```
