# frozen_string_literal: true

# Groups in the admin panel.
#
# Any admin may look at groups. Only a superadmin may change them, because a
# group membership will grant access to OAuth apps: adding someone to a group
# is a grant of access, the same as an app permission. System groups follow
# user attributes, so nobody may rename or delete them here.
class Admin::GroupsController < Admin::BaseController
  keyboard_hint :list, only: :index
  include ShowsGroupNestings

  before_action :set_group, only: [:show, :edit, :update, :destroy]
  before_action { authorize @group || Group }

  def index
    @groups = policy_scope(Group).order(:name)
    if params[:search].present?
      term = "%#{Group.sanitize_sql_like(params[:search].to_s.strip)}%"
      @groups = @groups.where("name ILIKE :t OR slug ILIKE :t OR description ILIKE :t", t: term)
    else
      @sections = GroupSections.new(@groups).to_a
    end
    # Members of the groups inside a group count too, as they do for app access.
    @member_counts = EffectiveGroupMembership.for_readers.group(:group_id).count
  end

  def show
    @memberships = @group.memberships.includes(:user, :added_by).order(:created_at)
    @memberships = @memberships.where(user_id: User.search(params[:search]).select(:id)) if params[:search].present?
    @membership = @group.memberships.build
    @removal_impact = GroupRemovalImpact.new(@group, viewer: current_user)
    @grants = @group.grants.includes(:grantee).order(:created_at)
    @inherited_grants = GroupGrant.active.covering(@group).where.not(group_id: @group.id).includes(:grantee, :group).order(:created_at)
    @grantee_groups = Group.order(:name).where.not(id: @group.id)
    load_nestings
  end

  def new
    @group = Group.new
  end

  def create
    @group = Group.new(group_params.merge(kind: "manual", created_by: current_user))

    if @group.save
      redirect_to admin_group_path(@group), notice: "The group was created."
    else
      render :new, status: :unprocessable_content
    end
  end

  def edit
  end

  def update
    if @group.update(group_params.except(:slug))
      redirect_to admin_group_path(@group), notice: "The group was updated."
    else
      render :edit, status: :unprocessable_content
    end
  end

  def destroy
    @group.destroy
    redirect_to admin_groups_path, notice: "Group was deleted. Its members were removed."
  end

  private

  def set_group
    @group = Group.find_by!(slug: params[:id])
  end

  def group_params
    params.require(:group).permit(:name, :slug, :description, :purpose, :waives_code_of_conduct, :waives_slack)
  end

  def refusal(_query)
    if policy(Group).create?
      [admin_group_path(@group), "System groups follow user attributes and can't be changed by hand."]
    else
      [admin_groups_path, "Only a superadmin can change groups."]
    end
  end

end
