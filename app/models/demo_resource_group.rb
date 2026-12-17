class DemoResourceGroup
  include ActiveModel::Model
  include ActiveModel::Attributes

  attribute :id, :string
  attribute :environment_id, :integer
  attribute :name, :string
  attribute :summary, :string
  attribute :resource_ids, default: -> { [] }

  attr_writer :member_resources

  validates :name, presence: true

  def self.model_name
    ActiveModel::Name.new(self, nil, "ResourceGroup")
  end

  def persisted?
    id.present?
  end

  def new_record?
    !persisted?
  end

  def to_param
    id&.to_s
  end

  def resources
    Array(@member_resources)
  end
end
