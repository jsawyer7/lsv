# The Decision Trail is append-only. Admins can read it; nobody creates, edits or
# deletes rows through the dashboard (bots append through MCP).
class DecisionTrailPolicy < AdminPolicy
  def create?
    false
  end

  def update?
    false
  end

  def destroy?
    false
  end
end
