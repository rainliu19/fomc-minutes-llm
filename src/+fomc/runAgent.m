function [answer, structured, calls, s] = runAgent(question, asOf, nvp)
%runAgent Ask one question; returns the answer, any structured output and the tool calls.
%   [answer, structured, calls, s] = fomc.runAgent(question, asOf, Name=Value)
%   Starts a session (fomc.newSession) and runs one turn through the organizer
%   (fomc.agents.run). The agent sees only what was public by the anchor date. s is the session,
%   to continue with fomc.runTurn(s, ...).
%
%   See also fomc.newSession, fomc.agents.run, fomc.chat

    arguments (Input)
        question (1,1) string               % the question
        asOf (1,1) datetime = NaT           % anchor date (default: latest release)
        nvp.Config (1,1) struct = fomc.config()  % settings
        nvp.Format (1,1) string {mustBeMember(nvp.Format, ["chat", "analysis"])} = "chat"  % "analysis": structured output with grounding check
        nvp.MeetingDate (1,1) datetime = NaT  % meeting to focus on
        nvp.Llm = []                        % model function for tests
        nvp.AgentLlm = []                   % model factory for the specialists, for tests
        nvp.Data = []                       % data, for tests
        nvp.TracePath (1,1) string = ""     % where to write the trace
    end
    arguments (Output)
        answer                              % the answer text
        structured                          % score or analysis output, [] for a chat answer
        calls struct                        % tool-call records
        s (1,1) struct                      % the session
    end

    % Default anchor: the latest minutes release in the data
    if isnat(asOf)
        if isempty(nvp.Data)
            asOf = fomc.latestAnchor();
        else
            asOf = fomc.latestAnchor(nvp.Data);
        end
    end
    % If a meeting was named, point the question at it
    if ~isnat(nvp.MeetingDate)
        question = "Focus on the FOMC meeting that ended on " + fomc.util.fmtDate(nvp.MeetingDate) + ". " + question;
    end
    % Start a session and run one turn
    s = fomc.newSession(asOf, nvp.Config, Llm=nvp.Llm, AgentLlm=nvp.AgentLlm, Data=nvp.Data, TracePath=nvp.TracePath);
    [s, answer, structured, calls] = fomc.agents.run(s, question, Format=nvp.Format);
end
