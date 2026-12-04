#include <algorithm>
#include <chrono>
#include <cstddef>
#include <fstream>
#include <iomanip>
#include <iostream>
#include <optional>
#include <queue>
#include <random>
#include <sstream>
#include <stdexcept>
#include <string>
#include <unordered_map>
#include <vector>

using Numbers = std::vector<int>;
using Counts = std::unordered_map<int, std::size_t>;
using Heap = std::priority_queue<int>;

struct Median {
    std::optional<double> value;
    bool removed = false;
};

Median fromMiddle(int left, int right) {
    // Преобразование до сложения защищает от переполнения int.
    return {(static_cast<double>(left) + right) / 2, left == right};
}

Median removeMedian(Numbers& data, std::size_t n) {
    if (n == 0) return {};
    Numbers sorted = data;
    std::sort(sorted.begin(), sorted.end());
    int left = sorted[(n - 1) / 2];
    Median result = fromMiddle(left, sorted[n / 2]);
    if (result.removed) data.erase(std::find(data.begin(), data.end(), left));
    return result;
}

Counts makeCounts(const Numbers& input) {
    Counts data;
    for (int value : input) ++data[value];
    return data;
}

Median removeMedian(Counts& data, std::size_t n) {
    if (n == 0) return {};
    Numbers keys;
    keys.reserve(data.size());
    for (const auto& entry : data) keys.push_back(entry.first);
    std::sort(keys.begin(), keys.end());

    std::size_t passed = 0;
    int left = 0, right = 0;
    for (int key : keys) {
        // Частота ключа занимает сразу несколько позиций.
        if (passed <= (n - 1) / 2) left = key;
        passed += data.at(key);
        if (passed > n / 2) {
            right = key;
            break;
        }
    }
    Median result = fromMiddle(left, right);
    if (result.removed && --data.at(left) == 0) data.erase(left);
    return result;
}

Heap makeHeap(const Numbers& input) {
    return Heap(input.begin(), input.end());
}

Median removeMedian(Heap& data, std::size_t n) {
    if (n == 0) return {};
    Numbers popped;
    popped.reserve(n / 2 + 1);
    for (std::size_t i = 0; i <= n / 2; ++i) {
        popped.push_back(data.top());
        data.pop();
    }
    Median result = fromMiddle(popped[(n - 1) / 2], popped[n / 2]);
    // Последнее извлечённое значение входит в центральную пару.
    if (result.removed) popped.pop_back();
    for (int value : popped) data.push(value);
    return result;
}

Numbers contents(const Counts& data) {
    Numbers values;
    for (const auto& entry : data) values.insert(values.end(), entry.second, entry.first);
    return values;
}

Numbers contents(Heap data) {
    Numbers values;
    values.reserve(data.size());
    while (!data.empty()) {
        values.push_back(data.top());
        data.pop();
    }
    return values;
}

const std::string names[] = {"vector", "unordered_map", "priority_queue"};

void printResult(const std::string& name, Median result, const Numbers& values) {
    std::cout << name << ": median ";
    if (result.value) std::cout << std::fixed << std::setprecision(1) << *result.value;
    else std::cout << "undefined";
    std::cout << ", removed " << (result.removed ? "yes" : "no") << ", remaining:";
    for (int value : values) std::cout << ' ' << value;
    if (values.empty()) std::cout << " (empty)";
    std::cout << '\n';
}

void demonstrate() {
    std::cout << "Enter space-separated integers or an empty line:\n";
    std::string line;
    if (!std::getline(std::cin, line)) return;
    std::istringstream input(line);
    Numbers array;
    std::string token;
    while (input >> token) {
        std::istringstream number(token);
        int value;
        if (!(number >> value) || !number.eof()) {
            std::cout << "Invalid integer input.\n";
            return;
        }
        array.push_back(value);
    }
    auto n = array.size();
    Counts counts = makeCounts(array);
    Heap heap = makeHeap(array);
    Median a = removeMedian(array, n), b = removeMedian(counts, n), c = removeMedian(heap, n);
    printResult(names[0], a, array);
    printResult(names[1], b, contents(counts));
    printResult(names[2], c, contents(heap));
}

using Clock = std::chrono::steady_clock;

long long nanoseconds(Clock::time_point begin, Clock::time_point end) {
    return std::chrono::duration_cast<std::chrono::nanoseconds>(end - begin).count();
}

bool heapMatches(Heap& data, const Numbers& expected) {
    if (data.size() != expected.size()) return false;
    for (auto it = expected.rbegin(); it != expected.rend(); ++it) {
        if (data.top() != *it) return false;
        data.pop();
    }
    return true;
}

void measure(int kind, const Numbers& input, const Numbers& expected, int median,
             std::size_t distinct, const std::string& dataset, int repeat, std::ostream& csv) {
    Clock::time_point start, ready, end;
    Median result;
    std::size_t remainingCount;
    bool matches;

    // Проверка результата выполняется после остановки таймера.
    if (kind == 0) {
        start = Clock::now();
        Numbers data = input;
        ready = Clock::now();
        result = removeMedian(data, input.size());
        end = Clock::now();
        remainingCount = data.size();
        std::sort(data.begin(), data.end());
        matches = data == expected;
    } else if (kind == 1) {
        start = Clock::now();
        Counts data = makeCounts(input);
        ready = Clock::now();
        result = removeMedian(data, input.size());
        end = Clock::now();
        Numbers remaining = contents(data);
        remainingCount = remaining.size();
        std::sort(remaining.begin(), remaining.end());
        matches = remaining == expected;
    } else {
        start = Clock::now();
        Heap data = makeHeap(input);
        ready = Clock::now();
        result = removeMedian(data, input.size());
        end = Clock::now();
        remainingCount = data.size();
        matches = heapMatches(data, expected);
    }

    if (result.value != median || !result.removed || !matches) {
        throw std::runtime_error("Incorrect result: " + names[kind]);
    }
    const auto prep = nanoseconds(start, ready);
    const auto elapsed = nanoseconds(ready, end);
    if (repeat > 0) {
        csv << dataset << ',' << input.size() << ',' << repeat << ',' << names[kind] << ','
            << distinct << ',' << prep << ',' << elapsed << ',' << prep + elapsed << ','
            << static_cast<int>(*result.value) << ",1," << remainingCount << ",1\n";
    }
}

void benchmark() {
    constexpr int repeats = 30, warmups = 2;
    int measurements = 0;
    std::mt19937 generator(202606);
    std::ostringstream csv;
    csv << "dataset,n,repeat,structure,distinct_count,prep_ns,algorithm_ns,total_ns,"
           "median,removed,remaining_count,correct\n";
    for (bool wide : {true, false}) {
        const std::string dataset = wide ? "wide" : "repeated";
        for (int n : {101, 1001, 10001, 100001}) {
            std::uniform_int_distribution<int> distribution(
                wide ? -10 * n : -50, wide ? 10 * n : 49);
            for (int trial = 0; trial < warmups + repeats; ++trial) {
                Numbers input(n);
                for (int& value : input) value = distribution(generator);
                Numbers expected = input;
                std::sort(expected.begin(), expected.end());
                std::size_t distinct = 1;
                for (int i = 1; i < n; ++i) distinct += expected[i] != expected[i - 1];
                int median = expected[n / 2];
                expected.erase(expected.begin() + n / 2);

                int repeat = trial - warmups + 1;
                for (int offset = 0; offset < 3; ++offset) {
                    // Циклический сдвиг меняет порядок запуска структур.
                    int kind = (trial + offset) % 3;
                    measure(kind, input, expected, median, distinct, dataset, repeat, csv);
                    if (repeat > 0) ++measurements;
                }
            }
        }
    }
    std::ofstream output("results.csv");
    output << csv.str();
    output.close();
    if (!output) throw std::runtime_error("Could not write results.csv");
    std::cout << "Benchmark completed.\n"
              << measurements << " measurements saved to results.csv.\n";
}

int main() {
    std::string choice;
    while (true) {
        std::cout << "Lab 6. Variant 6\n1 - Demonstration\n2 - Benchmark\n0 - Exit\nChoice: ";
        if (!std::getline(std::cin, choice) || choice == "0") break;
        if (choice == "1") demonstrate();
        else if (choice == "2") {
            try {
                benchmark();
            } catch (const std::exception& error) {
                std::cerr << error.what() << '\n';
            }
        } else std::cout << "Invalid choice.\n";
    }
    return 0;
}
