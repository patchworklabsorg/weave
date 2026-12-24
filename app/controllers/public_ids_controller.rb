# frozen_string_literal: true

# GET /id/:public_id — send a person to the page for a pasted public id.
#
# The command bar offers "Open usr_k5qx9z in Weave" from any Patchwork app,
# because a prefix belongs to one model in one app
# (internal-docs/encoded-id-prefixes.md). It knows which app owns the id. It
# does not know whether the record exists or whether this person may see it.
# That is decided here.
#
# Unlike the search endpoint, this is a top-level navigation in a tab the
# person is looking at, so it needs no CORS and it may redirect. Sending a
# signed-out person to sign in is right here and would be a bug there.
#
# An id the viewer may not open is answered exactly like one that does not
# exist. Both lookups return a page only when the viewer may open it, so "not
# found" already covers both, and telling them apart would say that a record
# exists to someone who may not see it. An admin page wins over a member page.
class PublicIdsController < ApplicationController
  before_action :authenticate_user!

  def show
    path = AdminPublicIdLookup.new(current_user, impersonating: impersonating?).find(params[:public_id])&.path ||
           MemberPublicIdLookup.new(current_user).find(params[:public_id])
    return redirect_to path if path

    respond_to do |format|
      format.html { render "not_found", status: :not_found }
      format.json { render json: { error: "not found" }, status: :not_found }
    end
  end

end
