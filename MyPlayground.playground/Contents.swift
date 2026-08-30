import Foundation

struct Foo: Hashable {
    let value: Int
    
    func hash(into hasher: inout Hasher) {
        // terrible
        hasher.combine(1)
    }
}

var dict: [Foo: Int] = [:]

dict[Foo(value: 1)] = 1
dict[Foo(value: 2)] = 2
dict[Foo(value: 3)] = 3

dict.values
