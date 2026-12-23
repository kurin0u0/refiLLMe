/// The message that sets a stopped conversation going again.
public enum ContinueMessage {
    /// Every message of ours begins with this. It tells people where the message came from,
    /// and it is how we find it again in the queue.
    public static let marker = "[refiLLMe]"

    public static let english = """
        \(marker) The usage limit has reset, so refiLLMe sent this message automatically. \
        Check what is already done, then carry on from where you stopped. \
        If a subtask was cut off by the limit, start it again.
        """

    public static let chinese = """
        \(marker) 额度已经重置，这条消息由 refiLLMe 自动发送。\
        请先检查已经完成的部分，再从停下的地方接着做。\
        如果有子任务因为额度中断，请重新启动它。
        """

    public static func isOurs(_ text: String) -> Bool { text.hasPrefix(marker) }
}
