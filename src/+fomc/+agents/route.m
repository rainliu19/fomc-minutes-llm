function [stages, name] = route(question)
%route Which agents run for a question, in stages, chosen by code.
%   [stages, name] = fomc.agents.route(question)
%   Needs the agents and their order (fomc.agents.catalog, the stages line of
%   agents/organizer.md); fomc.agents.run then runs the stages in order. The triggers are the
%   harness's own (fomc.focus.wantsScoring, fomc.focus.asksEffectsAhead), so the same questions
%   get the same lookups. A model could choose here later, when the code rules find nothing.
%
%   See also fomc.agents.catalog, fomc.agents.run

    arguments (Input)
        question            % the user's question
    end
    arguments (Output)
        stages              % one struct array of agents (fomc.agents.catalog entries) per stage
        name                % "score", "household" or "other" (agents/organizer.md says what each runs)
    end

    c = fomc.agents.catalog();
    order = cellfun(@(g) strip(split(g, "+")).', strip(split(c([c.name] == "organizer").stages, ">")), UniformOutput=false);
    if fomc.focus.wantsScoring(question)
        name = "score";
        order = {"scorer"};
    elseif fomc.focus.asksEffectsAhead(lower(question))
        name = "household";
    else
        name = "other";
        order = order(1);
    end
    % Keep the agents in the order the stages line gives (the writer sees their texts in that order)
    stages = cellfun(@(n) c(cellfun(@(x) find([c.name] == x), cellstr(n))), order, UniformOutput=false);
end
