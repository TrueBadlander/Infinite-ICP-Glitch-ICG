import Types "../Types";
import Time "mo:base/Time";
import Buffer "mo:base/Buffer";
import Array "mo:base/Array";
import Nat "mo:base/Nat";
import Principal "mo:base/Principal";

module LoggingHelpers {
  // Type aliases
  type EventType = Types.EventType;
  type Event = Types.Event;
  
  // Event log state structure
  public type EventLogState = {
    events : [Event];
    next_id : Nat;
    max_size : Nat;
  };
  
  // Add event to log - receives state, returns new state
  public func add_event(
    state : EventLogState,
    eventType : EventType,
    details : ?Text,
    caller : ?Principal
  ) : EventLogState {
    let event : Event = {
      id = state.next_id;
      timestamp = Time.now();
      eventType = eventType;
      details = details;
      caller = caller;
    };
    
    let new_id = state.next_id + 1;
    
    // Append to log (manage size limit)
    let newLog = Buffer.Buffer<Event>(state.max_size);
    
    // Add existing events
    for (e in state.events.vals()) {
      newLog.add(e);
    };
    
    // Add new event
    newLog.add(event);
    
    // Keep only last max_size (circular buffer)
    let finalEvents = if (newLog.size() > state.max_size) {
      let toKeep = Buffer.Buffer<Event>(state.max_size);
      var i = newLog.size() - state.max_size;
      while (i < newLog.size()) {
        toKeep.add(newLog.get(i));
        i += 1;
      };
      Buffer.toArray(toKeep);
    } else {
      Buffer.toArray(newLog);
    };
    
    {
      events = finalEvents;
      next_id = new_id;
      max_size = state.max_size;
    };
  };
  
  // Get all events (most recent first)
  public func get_events(events : [Event]) : [Event] {
    let reversed = Buffer.Buffer<Event>(events.size());
    var i = events.size();
    while (i > 0) {
      i -= 1;
      reversed.add(events[i]);
    };
    Buffer.toArray(reversed);
  };
  
  // Get recent events (last N)
  public func get_recent_events(events : [Event], limit : Nat) : [Event] {
    let count = if (events.size() > limit) { limit } else { events.size() };
    let result = Buffer.Buffer<Event>(count);
    var i = events.size();
    var added = 0;
    while (i > 0 and added < count) {
      i -= 1;
      result.add(events[i]);
      added += 1;
    };
    Buffer.toArray(result);
  };
  
  // Get event by ID
  public func get_event(events : [Event], id : Nat) : ?Event {
    Array.find<Event>(events, func(e) { e.id == id });
  };
  
  // Get events in time range
  public func get_events_range(
    events : [Event],
    startTime : Int,
    endTime : Int
  ) : [Event] {
    let filtered = Buffer.Buffer<Event>(events.size());
    for (e in events.vals()) {
      if (e.timestamp >= startTime and e.timestamp <= endTime) {
        filtered.add(e);
      };
    };
    // Return most recent first
    let reversed = Buffer.Buffer<Event>(filtered.size());
    var i = filtered.size();
    while (i > 0) {
      i -= 1;
      reversed.add(filtered.get(i));
    };
    Buffer.toArray(reversed);
  };
  
  // Get events count
  public func get_events_count(events : [Event]) : Nat {
    events.size();
  };
  // Get events filtered by type — parameter renders as a dropdown on the ICP Dashboard
  public func matches_type(e : Event, filter : Types.EventTypeFilter) : Bool {
    switch (filter, e.eventType) {
      case (#DistributionStarted,    #DistributionStarted)      true;
      case (#DistributionCompleted,  #DistributionCompleted(_)) true;
      case (#DistributionFailed,     #DistributionFailed(_))    true;
      case (#UnknownTransferSettled, #UnknownTransferSettled(_)) true;
      case (#BalanceSyncCompleted,   #BalanceSyncCompleted(_))  true;
      case (#BalanceSyncFailed,      #BalanceSyncFailed(_))     true;
      case (#SwapExecuted,           #SwapExecuted(_))          true;
      case (#SwapFailed,             #SwapFailed(_))            true;
      case (#PoolWithdrawCompleted,  #PoolWithdrawCompleted(_)) true;
      case (#PoolWithdrawFailed,     #PoolWithdrawFailed(_))    true;
      case (#RollbackInitiated,      #RollbackInitiated(_))     true;
      case (#RollbackCompleted,      #RollbackCompleted(_))     true;
      case (#RollbackFailed,         #RollbackFailed(_))        true;
      case (#CycleTopupCompleted,    #CycleTopupCompleted(_))   true;
      case (#CycleTopupFailed,       #CycleTopupFailed(_))      true;
      case (#TeamFeeSkipped,         #TeamFeeSkipped(_))        true;
      case (#TimerStarted,           #TimerStarted(_))          true;
      case (#TimerStopped,           #TimerStopped(_))          true;
      case (#ConfigChanged,          #ConfigChanged(_))         true;
      case (#Error,                  #Error(_))                 true;
      case (#Info,                   #Info(_))                  true;
      case _                                                    false;
    };
  };

  public func get_events_by_type(events : [Event], filter : Types.EventTypeFilter) : [Event] {
    let filtered = Buffer.Buffer<Event>(32);
    for (e in events.vals()) {
      if (matches_type(e, filter)) { filtered.add(e) };
    };
    // Return most recent first
    let reversed = Buffer.Buffer<Event>(filtered.size());
    var i = filtered.size();
    while (i > 0) {
      i -= 1;
      reversed.add(filtered.get(i));
    };
    Buffer.toArray(reversed);
  };

  // One page of the events that satisfy `keep`, most recent first.
  // `total` counts every match, so a caller can keep paging until offset >= total.
  public func page_matching(
    events : [Event],
    keep : Event -> Bool,
    offset : Nat,
    limit : Nat,
  ) : { events : [Event]; total : Nat } {
    let out = Buffer.Buffer<Event>(Nat.min(limit, 64));
    var total : Nat = 0;
    var i = events.size();
    while (i > 0) {
      i -= 1;
      let e = events[i];
      if (keep(e)) {
        if (total >= offset and total < offset + limit) { out.add(e) };
        total += 1;
      };
    };
    { events = Buffer.toArray(out); total = total };
  };
};
