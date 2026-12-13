#!/usr/bin/env bash
# Real chat speed: the running chat server, with and without the browser in the loop. Writes only results/<run>/.
#   scripts/chat-speed.sh direct  results/<run> <server log>   send the prompts with curl (thinking off, chat sampling)
#   scripts/chat-speed.sh browser results/<run> <server log>   wait for the same number of replies typed in the page
# The server's own timings are read from its log in both cases, so both arms are measured the same way.
set -u -o pipefail
cd "$(dirname "$0")/.." || exit 1
MODE=${1:?direct|browser}; RUN=${2:?results/<run>}; LOG=${3:?server log}
PROMPTS=(
  "Explain how a bicycle stays upright, in about 150 words."
  "Give three tips for sleeping better, one sentence each."
  "Describe how coffee is roasted, in about 150 words."
  "Write a short poem about rain on a tin roof."
  "Giải thích vì sao bầu trời có màu xanh, khoảng 100 từ."
  "Viết một đoạn văn ngắn về Hà Nội vào mùa thu."
  "Write a Python function that checks whether a string is a palindrome, with two tests."
  "Explain what a hash map is to a beginner, in about 120 words."
)
mkdir -p "$RUN"; [ "$MODE" = direct ] && printf '%s\n' "${PROMPTS[@]}" > "$RUN/prompts.txt"
before=$(grep -c '       eval time' "$LOG")
case "$MODE" in
  direct)
    for p in "${PROMPTS[@]}"; do
      jq -n --arg p "$p" '{messages:[{role:"user",content:$p}],max_tokens:600,cache_prompt:false,chat_template_kwargs:{enable_thinking:false}}' |
        curl -fsS -m 180 http://127.0.0.1:8080/v1/chat/completions -H 'Content-Type: application/json' -d @- > /dev/null || { echo "request failed"; exit 1; }
      sleep 3
    done ;;
  browser)
    echo "Paste the ${#PROMPTS[@]} prompts from $RUN/prompts.txt into the chat page, each in a new chat, thinking off. Waiting..."
    until [ $(( $(grep -c '       eval time' "$LOG") - before )) -ge ${#PROMPTS[@]} ]; do sleep 2; done ;;
  *) echo "mode is direct or browser"; exit 1 ;;
esac
n=$(( $(grep -c '       eval time' "$LOG") - before ))
grep '       eval time' "$LOG" | tail -n "$n" | grep -oE '[0-9.]+ tokens per second' | awk -v m="$MODE" -v t="$(date -Is)" '{print t" "m" "$1}' >> "$RUN/speeds.txt"
awk -v m="$MODE" '$2==m{s+=$3;n++;r=r sprintf(" %.1f",$3)} END{printf "%s: %d replies, mean %.1f tok/s (%s)\n",m,n,s/n,r}' <(tail -n "$n" "$RUN/speeds.txt")
