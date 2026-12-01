# Corpus Sources are written only through the admin dashboard, by an admin, and
# are never deleted (old versions are kept).
class CorpusSourcePolicy < AdminPolicy
  def retire?
    user.admin?
  end

  def destroy?
    false
  end
end
