/// Whether [sessionId] names a side conversation's stream (ADR 0021): read-only, in memory, never the main session.
bool isSideSession(String sessionId) => sessionId.startsWith('side_');
