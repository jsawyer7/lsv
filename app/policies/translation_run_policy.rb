# Translation Runs are created and updated only through the admin dashboard, by an
# admin. They are never deleted.
class TranslationRunPolicy < AdminPolicy
  def destroy?
    false
  end
end
