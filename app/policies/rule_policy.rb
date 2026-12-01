# Rules are written only through the admin dashboard, by an admin, and are never
# deleted (old versions are kept).
class RulePolicy < AdminPolicy
  def retire?
    user.admin?
  end

  def destroy?
    false
  end
end
