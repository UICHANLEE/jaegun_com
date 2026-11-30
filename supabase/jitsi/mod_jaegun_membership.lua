-- Install on the conference MUC component AFTER token_verification.
-- Required VirtualHost: authentication="token", allow_empty_token=false;
-- NO anonymous/guest VirtualHost; app_id/app_secret match meeting-access.
-- MUC modules: token_verification, jaegun_membership. Disable recording/Jibri,
-- breakout rooms and guest dialing. Internal focus account alone is an admin.
-- Jicofo jicofo.conference.enable-auto-owner=false is required: only the
-- signed server moderator claim may determine an attendee's MUC affiliation.
-- jaegun_check_url = "https://<project>/functions/v1/meeting-access"
-- jaegun_check_secret = a distinct >=32-character JITSI_HOST_CHECK_SECRET
-- Policy gate JITSI_HOST_POLICY_APPROVED=strict-membership-v2 is set ONLY after
-- these settings, live moderator demotion, host capacity, retention and
-- cross-border terms are approved. A v1 host policy is no longer accepted.
local http = require "net.http";
local json = require "util.json";
local async = require "util.async";
local jid = require "util.jid";
local st = require "util.stanza";
local is_admin = module:require("util").is_admin;
local endpoint = module:get_option_string("jaegun_check_url");
local secret = module:get_option_string("jaegun_check_secret");
assert(endpoint and endpoint:match("^https://") and secret and #secret >= 32,
    "jaegun membership authorization configuration required");

local function check(room, actor, callback)
    local finished = false;
    local function complete(value)
        if finished then return; end
        finished = true;
        callback(value);
    end
    http.request(endpoint, { method = "POST"; headers = {
        ["Content-Type"] = "application/json";
        ["Authorization"] = "Bearer " .. secret;
    }; body = json.encode({ action = "host-check"; room = room; actorId = actor; }); },
    function(body, code)
        local result = code == 200 and json.decode(body or "") or nil;
        complete(result and result.allowed == true and type(result.moderator) == "boolean" and result or nil);
    end);
    module:add_timer(5, function() complete(nil); end);
end

local function authorize(event)
    local origin, stanza, room = event.origin, event.stanza, event.room;
    if is_admin(stanza.attr.from) then return; end
    local user = origin.jitsi_meet_context_user;
    local room_name = jid.node(stanza.attr.to);
    if not origin.auth_token or not user or type(user.id) ~= "string"
        or origin.jitsi_meet_room ~= room_name then
        origin.send(st.error_reply(stanza, "auth", "not-authorized", "Private membership required"));
        return true;
    end
    local wait, done = async.waiter();
    local grant;
    check(room_name, user.id, function(value) grant = value; done(); end);
    wait();
    if not grant then
        origin.send(st.error_reply(stanza, "auth", "not-authorized", "Meeting access expired or revoked"));
        return true;
    end
    if room then
        room:set_affiliation(true, jid.bare(stanza.attr.from), grant.moderator and "owner" or "member");
    end
end
module:hook("muc-room-pre-create", authorize, 90);
module:hook("muc-occupant-pre-join", authorize, 90);

-- Tokens expire after 60s for entry, not during a valid call. Current membership,
-- admission, moderation authority, meeting end and expiry are checked every 15s.
-- Reconcile roles from the live backend grant, NEVER from the old JWT's role.
-- Transport/backend failure kicks occupants (fail closed), never extends access.
module:add_timer(15, function()
    local muc = module:depends("muc");
    for room in muc.each_room() do
        for nick, occupant in room:each_occupant() do
            if not is_admin(occupant.bare_jid) then
                local current_room, current_nick = room, nick;
                local current_bare = occupant.bare_jid;
                local actor;
                for full_jid in pairs(occupant.sessions) do
                    local session = prosody.full_sessions[full_jid];
                    local user = session and session.jitsi_meet_context_user;
                    if user then actor = user.id; break; end
                end
                if not actor then
                    current_room:set_role(true, current_nick, nil, "Membership required");
                else
                    check(jid.node(current_room.jid), actor, function(grant)
                        local present = current_room:get_occupant_by_nick(current_nick);
                        if not present or present.bare_jid ~= current_bare then return; end
                        if not grant then
                            current_room:set_role(true, current_nick, nil, "Meeting access expired or revoked");
                            return;
                        end
                        local affiliation = grant.moderator and "owner" or "member";
                        if current_room:get_affiliation(current_bare) ~= affiliation then
                            current_room:set_affiliation(true, current_bare, affiliation);
                        end
                        local role = grant.moderator and "moderator" or "participant";
                        if present.role ~= role then
                            current_room:set_role(true, current_nick, role, "Current meeting authority");
                        end
                    end);
                end
            end
        end
    end
    return 15;
end);
