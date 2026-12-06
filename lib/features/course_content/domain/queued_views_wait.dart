/// How long a lesson being opened waits for the views still queued on this
/// device to reach the server before it asks the server for the lesson.
///
/// With a connection the server gets up to 8 seconds, so its answer already
/// includes those views. Without one nothing can be delivered: there is no
/// wait at all, the views stay in the queue and are sent when the connection
/// returns.
Duration queuedViewsDeliveryWait({required bool hasConnection}) =>
    hasConnection ? const Duration(seconds: 8) : Duration.zero;
