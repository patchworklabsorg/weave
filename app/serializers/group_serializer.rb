# frozen_string_literal: true

class GroupSerializer
  def initialize(group, options = {})
    @group = group
    @options = options
  end

  def as_json
    {
      id: @group.public_id,
      name: @group.name,
      slug: @group.slug,
      description: @group.description,
      kind: @group.kind,
      created_at: @group.created_at,
      updated_at: @group.updated_at
    }
  end

  def to_json(*args)
    as_json.to_json(*args)
  end

  class << self
    def render(group, options = {})
      new(group, options).as_json
    end

    def render_collection(groups, options = {})
      groups.map { |group| new(group, options).as_json }
    end

  end

end
